/// One place for optional overlay analysis parameters. The existing entry
/// advisor keeps its own behavior when [usePrediction] is false.
class AdviceConfig {
  static const usePrediction = true;
  static const useRegimeFilter = true;
  static const useMtfFilter = true;
  static const useSessionFilter = true;
  static const useBtcQuietHours = false;
  static const useNewsAnalysis = true;
  static const useDynamicRisk = true; // Paper mode only; overlay has no account.
  static const useAtrSltp = true;
  static const usePaperTradeManagement = true;
  static const usePaperPersistence = true;

  static const emaFast = 9;
  static const emaSlow = 21;
  static const atrPeriod = 14;
  static const slAtrH1 = 2.0;
  static const slAtrH4 = 0.75;
  static const structureBufferAtr = 0.25;
  static const minRewardRisk = 2.0;
  static const spreadRiskLimit = 0.15;
  static const maxAtrRatioH1 = 2.5;
  static const minTrendAtr = 0.15;
  static const swingLookback = 20;
  static const mtfWeights = <String, double>{
    '15m': 1,
    '30m': 1,
    '1h': 2,
    '4h': 3,
  };
  static const minAlignment = 0.65;
  static const minSlDistance = <String, double>{'XAUUSD': 5, 'BTCUSD': 250};
  static const minTpDistance = <String, double>{'XAUUSD': 10, 'BTCUSD': 500};
  static const maxSpread = <String, double>{'XAUUSD': 3, 'BTCUSD': 150};
  static const newsCacheSeconds = 900;
  static const newsLookbackHours = 24;
  static const newsOppositionThreshold = 0.35;
  static const singleConfirmationRiskMultiplier = 0.5;
  static const blackoutMinutesBefore = 60;
  static const blackoutMinutesAfter = 15;
  static const newsMaxResults = 30;
  static const goldSessionStartUtcHour = 7;
  static const goldSessionEndUtcHour = 22;
  static const btcQuietStartUtcHour = 2;
  static const btcQuietEndUtcHour = 5;
  static const paperMaxDrawdown = 0.10;
  static const paperMaxLosingStreak = 3;
  static const paperMaxExposureFraction = 1.0;
  static const paperPartialFraction = 0.5;
  static const paperPartialAtR = 1.0;
  static const paperBreakevenBufferAtr = 0.25;
  static const paperTrailingAtr = 2.0;
  static const paperFeeRate = 0.001;
  static const paperSpreadRate = 0.0002;
  static const paperSlippageRate = 0.0001;
  static const entryPullbackAtr = 0.25;
  static const volatileEntryPullbackAtr = 0.5;
  static const entryZoneAtr = 0.1;
  static const volatileStopMultiplier = 1.5;
  static const newsStopBufferAtr = 0.25;
  static const entryPlanValidityMinutes = 15;
}
