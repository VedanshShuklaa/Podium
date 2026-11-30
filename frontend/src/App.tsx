// App shell: header with the mark, wordmark, tabs, network and wallet; hash routes for Vault, Curate and Replay.

import { useEffect, useMemo, useRef, useState } from "react";
import { addresses, explorer } from "./chain/config";
import { useVault, useWallet } from "./chain/vault";
import { CuratePage } from "./Curate";
import { ReplayPage } from "./replay/Replay";
import { Mark, NetIcon, Spinner, Wordmark, shortAddr } from "./ui";
import { VaultPage, type Live } from "./Vault";

type Route = "vault" | "curate" | "replay";

function routeOf(hash: string): Route {
  const h = hash.replace(/^#\/?/, "");
  return h === "curate" || h === "replay" ? h : "vault";
}

function useHash() {
  const [hash, setHash] = useState(() => window.location.hash);
  useEffect(() => {
    const on = () => setHash(window.location.hash);
    window.addEventListener("hashchange", on);
    return () => window.removeEventListener("hashchange", on);
  }, []);
  return hash;
}

/** Chain time, advanced locally between polls so the countdown moves every second. */
function useNow(chainTs: number | undefined) {
  const base = useRef({ ts: 0, at: 0 });
  const [, tick] = useState(0);
  useEffect(() => {
    if (chainTs) base.current = { ts: chainTs, at: Date.now() };
  }, [chainTs]);
  useEffect(() => {
    const t = setInterval(() => tick((x) => x + 1), 1000);
    return () => clearInterval(t);
  }, []);
  const b = base.current;
  return b.at ? b.ts + (Date.now() - b.at) / 1000 : Date.now() / 1000;
}

export function App() {
  const hash = useHash();
  const route = routeOf(hash);
  const wallet = useWallet();
  const vault = useVault(route === "replay" ? null : wallet.address);
  const now = useNow(vault.snap?.ts);
  const ready = !!vault.snap;

  useEffect(() => {
    const id = hash.replace(/^#\/?/, "");
    if (id === "leaderboard") document.getElementById("leaderboard")?.scrollIntoView();
    else window.scrollTo(0, 0);
  }, [hash, ready]);

  const live: Live | null = useMemo(
    () => (vault.snap ? { snap: vault.snap, feed: vault.feed, launch: vault.launch, now, refresh: vault.refresh, wallet } : null),
    [vault.snap, vault.feed, vault.launch, now, vault.refresh, wallet],
  );

  const tab = (r: Route | "leaderboard", label: string) => {
    const on = r === "leaderboard" ? hash === "#leaderboard" : route === r && !(r === "vault" && hash === "#leaderboard");
    return (
      <a className={"nav" + (on ? " on" : "")} href={"#" + r} aria-current={on ? "page" : undefined}>
        {label}
      </a>
    );
  };

  let walletBtn;
  if (!wallet.address)
    walletBtn = (
      <button className="btn btn-soft" type="button" onClick={() => void wallet.connect().catch(() => {})}>
        {wallet.hasWallet ? "Connect" : "Get a wallet"}
      </button>
    );
  else if (!wallet.onChain)
    walletBtn = (
      <button className="btn btn-pink" type="button" onClick={() => void wallet.switchChain().catch(() => {})}>
        Switch network
      </button>
    );
  else
    walletBtn = (
      <a className="btn btn-grey" href={`${explorer}/address/${wallet.address}`} target="_blank" rel="noopener">
        {shortAddr(wallet.address)}
      </a>
    );

  return (
    <>
      <header className="shell">
        <a href="#vault" className="brand" aria-label="Podium, vault">
          <Mark />
          <Wordmark />
        </a>
        <nav aria-label="Main" className="navs">
          {tab("vault", "Vault")}
          {tab("leaderboard", "Leaderboard")}
          {tab("curate", "Curate")}
          {tab("replay", "Replay")}
        </nav>
        <div className="shell-end">
          <span className="pill">
            <NetIcon />
            Unichain Sepolia
          </span>
          {walletBtn}
        </div>
      </header>

      {vault.error && route !== "replay" && (
        <div className="banner" role="alert">
          <p>Can't reach Unichain Sepolia right now ({vault.error}). Retrying every few seconds.</p>
        </div>
      )}

      <main>
        {route === "replay" ? (
          <ReplayPage />
        ) : !live ? (
          <p className="pill" style={{ marginTop: 12 }}>
            <Spinner />
            Reading the vault from Unichain Sepolia
          </p>
        ) : route === "curate" ? (
          <CuratePage live={live} />
        ) : (
          <VaultPage live={live} />
        )}
      </main>

      <footer className="foot">
        <span>Test tokens on a testnet. Worthless by design.</span>
        <a href={`${explorer}/address/${addresses.hook}`} target="_blank" rel="noopener">
          Hook contract
        </a>
        <a href={`${explorer}/address/${addresses.lens}`} target="_blank" rel="noopener">
          Lens contract
        </a>
      </footer>
    </>
  );
}
