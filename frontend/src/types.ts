// The run bundle written by pipeline/report.py. Large integers travel as strings.

export interface Figure<T> {
  value: T;
  source: string;
  unit?: string;
}

export interface CuratorSummary {
  sleeve: number;
  curator_id: number;
  label: string;
  return: number;
  epochs_scored: number;
  final_record: number;
  max_drawdown: number;
  final_weight: number;
  mean_weight: number;
  mean_idle_share: number;
  status: string;
  demoted_at_epoch: number | null;
  moves_accepted: number;
  moves_refused: Record<string, number>;
  fee_shares: string;
}

export interface Summary {
  run: string;
  rows: [number, number];
  window: Figure<[number, number]>;
  vault_return: Figure<number>;
  passive_return: Figure<number>;
  standalone_passive_lp_return: Figure<number | null>;
  curators: CuratorSummary[];
  best_in_hindsight: Figure<string>;
  measured_regret: Figure<number>;
  regret_bound: Figure<number>;
  moves: Figure<{ submitted: number; accepted: number; refused_by_reason: Record<string, number>; deliberate_refusals: number }>;
  demotions: Figure<number>;
  liquidity_share: Figure<{ mean: number; max: number }>;
  gas: Figure<{
    settle_median: number;
    set_range_median: number;
    settle_usd_at_median_base_fee: number;
    settle_usd_at_p90_base_fee: number;
    eth_usd: number;
  }>;
  scale: Figure<{ swaps_replayed: number; settlements: number; tests: number }>;
  checks: Record<string, boolean>;
}

export interface SleeveSeries {
  id: number;
  curator_id: number;
  label: string;
  kind: "passive" | "curator";
  epoch: number[];
  weight: number[];
  score: number[];
  record: number[];
  growth: number[];
  nav: string[];
  lower: number[];
  upper: number[];
  in_range: boolean[];
  status: string[];
}

export interface Move {
  ts: number;
  sleeve: number;
  lower: number;
  upper: number;
  accepted: boolean;
  code: number;
  deliberate: boolean;
}

export type FeedEvent =
  | { ts: number; kind: "refusal"; sleeve: number; code: number; deliberate: boolean; text: string; lower: number; upper: number }
  | { ts: number; kind: "fee"; sleeve: number; shares: string }
  | { ts: number; kind: "demotion"; sleeve: number; record: number };

export interface Bundle {
  dataset: { id: string; label: string; chain_id: number; pool_id: string; blocks: [number, number]; first_tx: string; last_tx: string };
  provenance: {
    swaps_sha256: string;
    tape_bin_sha256: string;
    rows: Record<string, number>;
    sources: string[];
    cross_check: { host: string; missing: number; extra: number; mismatched: number } | null;
    git_commit?: string;
  };
  run: { id: string; label: string; rows: [number, number] };
  config: Record<string, string | number>;
  price: { ts: number[]; tick: number[]; /** Millionths travelled by the square root of the price in each step. */ path?: number[] };
  epochs: { epoch: number[]; ts: number[]; twap_tick: number[]; share_price: number[]; vault_growth: number[] };
  sleeves: SleeveSeries[];
  moves: Move[];
  events: FeedEvent[];
  summary: Summary;
  real_stats: Record<string, unknown>;
}

export interface RunInfo {
  id: string;
  label: string;
  /** The month the run's window starts in, "2025-02". The first run listed for a month is the one that opens. */
  month: string;
  /** First and last settlement. */
  from: number;
  to: number;
}

export interface RunIndex {
  /** Real swaps in all the tapes together, and how many of the tapes are complete 30-day windows. */
  swaps: number;
  windows: number;
  runs: RunInfo[];
}
