"""Chronologically validated entry model for broker M1 history.

Runs on the MT5 desktop feed, never on each tick. Research output only.
"""
def m5_bars(rows):
    groups = {}
    for row in rows:
        groups.setdefault(int(row['time']) // 300, []).append(row)
    bars = []
    for bucket, group in sorted(groups.items()):
        if len(group) != 5 or int(group[0]['time']) != bucket * 300:
            continue
        if int(group[-1]['time']) != bucket * 300 + 240:
            continue
        bars.append({'time': bucket * 300, 'close': float(group[-1]['close']),
                     'high': max(float(x['high']) for x in group),
                     'low': min(float(x['low']) for x in group)})
    return bars


def atr(bars, i):
    return sum(max(bars[j]['high'] - bars[j]['low'],
                   abs(bars[j]['high'] - bars[j - 1]['close']),
                   abs(bars[j]['low'] - bars[j - 1]['close']))
               for j in range(i - 13, i + 1)) / 14


def features(bars, i):
    close = bars[i]['close']
    volatility = atr(bars, i)
    if volatility <= 0 or close <= 0:
        return None
    return [(close - bars[i - 6]['close']) / volatility,
            (close - bars[i - 24]['close']) / volatility,
            (close - bars[i - 48]['close']) / volatility,
            (close - bars[i]['low']) / volatility,
            volatility / close * 100]


def examples(bars, buy, spread, minimum_stop):
    result = []
    for i in range(50, len(bars) - 13):
        x = features(bars, i)
        if x is None:
            continue
        risk = max(1.5 * atr(bars, i), minimum_stop * 1.2)
        entry = bars[i]['close'] + spread if buy else bars[i]['close']
        stop = entry - risk if buy else entry + risk
        take = entry + 2 * risk if buy else entry - 2 * risk
        win = False
        for j in range(i + 1, i + 13):
            if (bars[j]['low'] <= stop if buy
                    else bars[j]['high'] + spread >= stop):
                break
            if (bars[j]['high'] >= take if buy
                    else bars[j]['low'] + spread <= take):
                win = True
                break
        result.append((x, int(win)))
    return result


def score(rows, bid, ask, minimum_stop):
    """Return BUY/SELL calibrated scores, or an unavailable reason."""
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    from sklearn.metrics import brier_score_loss

    bars = m5_bars(rows)
    if len(bars) < 500:
        return {'error': 'Minimal 500 candle M5 broker diperlukan'}
    current = features(bars, len(bars) - 1)
    if current is None:
        return {'error': 'Volatilitas broker tidak valid'}
    result = {'bar_time': bars[-1]['time']}
    for side, buy in [('buy', True), ('sell', False)]:
        data = examples(bars, buy, ask - bid, minimum_stop)
        if len(data) < 400:
            result[side] = None
            continue
        first = int(len(data) * 0.6)
        second = int(len(data) * 0.8)
        # 12-bar outcome horizon is excluded at both split boundaries.
        train, calibration, test = data[:first - 12], data[first:second - 12], data[second:]
        if any(len(set(y for _, y in part)) < 2
               for part in (train, calibration, test)):
            result[side] = None
            continue
        base = make_pipeline(StandardScaler(), LogisticRegression(max_iter=200))
        base.fit([x for x, _ in train], [y for _, y in train])
        calibration_logits = [[float(v)] for v in
                              base.decision_function([x for x, _ in calibration])]
        calibrator = LogisticRegression(max_iter=200)
        calibrator.fit(calibration_logits, [y for _, y in calibration])

        def predict(xs):
            logits = [[float(v)] for v in base.decision_function(xs)]
            return calibrator.predict_proba(logits)[:, 1]

        test_y = [y for _, y in test]
        test_p = predict([x for x, _ in test])
        test_brier = brier_score_loss(test_y, test_p)
        baseline = sum(test_y) / len(test_y)
        baseline_brier = brier_score_loss(test_y, [baseline] * len(test_y))
        probability = float(predict([current])[0])
        # Score is withheld if it fails to beat the constant-rate baseline.
        result[side] = {
            'score': probability if test_brier < baseline_brier else None,
            'test_count': len(test),
            'test_brier': float(test_brier),
            'baseline_brier': float(baseline_brier),
        }
    return result
