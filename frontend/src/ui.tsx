// Small shared pieces: the mark and wordmark, token icons, sleeve colours, number formats and a transaction runner.

import { useCallback, useState } from "react";
import { parseUnits } from "viem";

// ------------------------------------------------------------------ brand

/** Token mark "C, Filled": the POD coin with a three-step podium standing on its lower edge. */
export function Mark({ size = 34, title }: { size?: number; title?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 48 48" role={title ? "img" : undefined} aria-label={title} aria-hidden={title ? undefined : true}>
      <circle cx="24" cy="24" r="22" fill="#E0157A" />
      <path
        d="M9 33V19.5A1.5 1.5 0 0 1 10.5 18H18V10.5A1.5 1.5 0 0 1 19.5 9H28.5A1.5 1.5 0 0 1 30 10.5V24H37.5A1.5 1.5 0 0 1 39 25.5V33A3 3 0 0 1 36 36H12A3 3 0 0 1 9 33Z"
        fill="#FFFFFF"
      />
    </svg>
  );
}

/** Monoline "podium" with the pink i-dot. */
export function Wordmark({ height = 24 }: { height?: number }) {
  return (
    <svg width={(height * 202) / 64} height={height} viewBox="0 0 202 64" aria-hidden="true">
      <g fill="none" stroke="currentColor" strokeWidth="8" strokeLinecap="round">
        <path d="M4 24V58" />
        <circle cx="15" cy="35" r="11" />
        <circle cx="51" cy="35" r="11" />
        <circle cx="87" cy="35" r="11" />
        <path d="M98 12V46" />
        <path d="M112 24V46" />
        <path d="M126 24V35a11 11 0 0 0 22 0V24M148 35V46" />
        <path d="M162 24V46M162 33a9 9 0 0 1 18 0V46M180 33a9 9 0 0 1 18 0V46" />
      </g>
      <circle cx="112" cy="9" r="5" fill="#E0157A" />
    </svg>
  );
}

export function EthIcon({ size = 28 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true">
      <circle cx="12" cy="12" r="12" fill="#131318" />
      <path d="M12 4.5 7.5 12 12 14.6 16.5 12Z M12 15.6 7.5 13 12 19.5 16.5 13Z" fill="#FFFFFF" />
    </svg>
  );
}

export function UsdcIcon({ size = 28 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true">
      <circle cx="12" cy="12" r="12" fill="#2A78D6" />
      <circle cx="12" cy="12" r="6.5" fill="none" stroke="#FFFFFF" strokeWidth="2" />
    </svg>
  );
}

export function NetIcon() {
  return (
    <svg width="20" height="20" viewBox="0 0 20 20" aria-hidden="true">
      <rect width="20" height="20" rx="6" fill="#E0157A" />
      <path d="M10 4.5 11.6 8.4 15.5 10 11.6 11.6 10 15.5 8.4 11.6 4.5 10 8.4 8.4Z" fill="#FFFFFF" />
    </svg>
  );
}

export function Check({ ok }: { ok: boolean }) {
  return ok ? (
    <svg width="20" height="20" viewBox="0 0 20 20" aria-label="passes">
      <circle cx="10" cy="10" r="10" fill="#DCF4EA" />
      <path d="M6 10.5 8.8 13 14 7.5" fill="none" stroke="#0B7A45" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  ) : (
    <svg width="20" height="20" viewBox="0 0 20 20" aria-label="fails">
      <circle cx="10" cy="10" r="10" fill="#FBE3E1" />
      <path d="M7 7 13 13M13 7 7 13" fill="none" stroke="#B3261E" strokeWidth="2" strokeLinecap="round" />
    </svg>
  );
}

// ------------------------------------------------------------------ sleeve colours (dataviz categorical slots, by sleeve id)

export const HUE = ["#2A78D6", "#EB6834", "#1BAF7A", "#EDA100", "#7A5AF8", "#0E9AA7"];
export const TINT = ["#E1ECFB", "#FCE7DC", "#DCF4EA", "#FDF1D2", "#ECE7FE", "#D9F2F4"];
export const TINK = ["#1B4F95", "#8C3510", "#0D6B48", "#6F4C00", "#4B2FC0", "#08646C"];

export function Avatar({ id, name, small }: { id: number; name: string; small?: boolean }) {
  return (
    <span className={"av" + (small ? " av-sm" : "")} style={{ background: TINT[id], color: TINK[id] }} aria-hidden="true">
      {name.slice(0, 1)}
    </span>
  );
}

// ------------------------------------------------------------------ formats

const MINUS = "−";

export function pc(x: number, d = 2): string {
  const a = Math.abs(x * 100).toFixed(d);
  return (Number(a) === 0 ? "" : x > 0 ? "+" : MINUS) + a + "%";
}

export function usd(x: number, d = 2): string {
  return (x < 0 ? MINUS : "") + "$" + Math.abs(x).toLocaleString("en-US", { minimumFractionDigits: d, maximumFractionDigits: d });
}

export function num(x: number, d = 4): string {
  return x.toLocaleString("en-US", { minimumFractionDigits: 0, maximumFractionDigits: d });
}

/** A dollar-token amount: always two decimals, and a plain 0 for nothing. */
export const cents = (x: number): string => (x === 0 ? "0" : x.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 }));

/** A token amount as a plain number, for display only. */
export const units = (x: bigint, dec: number): number => Number(x) / 10 ** dec;

export function share(x: number): string {
  if (x <= 0) return "0%";
  if (x < 0.0001) return "<0.01%";
  return (x * 100).toFixed(2) + "%";
}

export function ago(ts: number, now: number): string {
  const s = Math.max(0, Math.round(now - ts));
  if (s < 45) return "just now";
  if (s < 3600) return Math.round(s / 60) + " min ago";
  if (s < 86400) return Math.round(s / 3600) + " h ago";
  return Math.round(s / 86400) + " d ago";
}

export function clock(s: number): string {
  const t = Math.max(0, Math.ceil(s));
  return Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0");
}

export const shortAddr = (a: string) => a.slice(0, 6) + "…" + a.slice(-4);

/** Parse what someone typed into a token amount; null when it isn't a positive number. */
export function parseAmount(s: string, dec: number): bigint | null {
  const t = s.trim();
  if (!/^\d*\.?\d*$/.test(t) || t === "" || t === ".") return null;
  try {
    const v = parseUnits(t, dec);
    return v > 0n ? v : null;
  } catch {
    return null;
  }
}

export const cleanNumber = (s: string) => s.replace(/,/g, ".").replace(/[^0-9.]/g, "").replace(/(\..*)\./g, "$1");

// ------------------------------------------------------------------ transactions

/** Runs wallet steps one after another and keeps what the button and status line need. */
export function useTx(onDone: () => void) {
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  const run = useCallback(
    async (steps: { label: string; go: () => Promise<unknown> }[], ok: string) => {
      setError(null);
      setDone(null);
      try {
        for (const s of steps) {
          setBusy(s.label);
          await s.go();
        }
        setDone(ok);
      } catch (e) {
        setError(e instanceof Error ? e.message : "Something went wrong.");
      } finally {
        setBusy(null);
        onDone();
      }
    },
    [onDone],
  );

  const reset = useCallback(() => {
    setError(null);
    setDone(null);
  }, []);

  return { busy, error, done, run, reset };
}

export function Spinner() {
  return <span className="spin" aria-hidden="true" />;
}
