"""Download closed BTCUSDT one-minute Binance candles to a reproducible CSV."""
import argparse
import csv
from datetime import datetime, timezone
import json
import time
from urllib.parse import urlencode
from urllib.request import urlopen
from trading_bot.tls import public_context


def timestamp(value: str) -> int:
    return int(datetime.fromisoformat(value).replace(tzinfo=timezone.utc).timestamp() * 1000)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--from-date', required=True, help='UTC YYYY-MM-DD')
    parser.add_argument('--to-date', required=True, help='UTC YYYY-MM-DD, exclusive')
    parser.add_argument('--out', required=True)
    args = parser.parse_args()
    start, end = timestamp(args.from_date), timestamp(args.to_date)
    if end <= start:
        raise ValueError('to-date must follow from-date')
    with open(args.out, 'w', newline='') as file:
        writer = csv.writer(file)
        writer.writerow(('time', 'open', 'high', 'low', 'close', 'volume'))
        while start < end:
            query = urlencode({'symbol': 'BTCUSDT', 'interval': '1m', 'startTime': start,
                               'endTime': end - 1, 'limit': 1000})
            with urlopen(f'https://data-api.binance.vision/api/v3/klines?{query}',
                         timeout=15, context=public_context()) as response:
                rows = json.load(response)
            if not rows:
                raise ValueError(f'No candles returned at {start}; download is incomplete')
            for row in rows:
                opened = int(row[0])
                if opened != start:
                    raise ValueError(f'Missing or unexpected candle at {start}; received {opened}')
                if int(row[6]) >= int(time.time() * 1000):
                    raise ValueError('Requested range includes an unclosed candle')
                writer.writerow((int(row[0] / 1000), row[1], row[2], row[3], row[4], row[5]))
                start += 60_000
            time.sleep(0.15)


if __name__ == '__main__':
    main()
