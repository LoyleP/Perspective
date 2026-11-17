// The Assemblée's public sittings (séances): the next one, the one under way, the one that just ended.
// Source: Tricoteuses "API Parlement" (Assemblée open data). The schedule lists every sitting; the votes
// (scrutins, one per amendment or article) show up there a few minutes after they happen, which is what makes
// "live" possible: a sitting is live while votes keep coming in.

import { pool } from "./db.js";

const API = "https://parlement.tricoteuses.fr";
const LIVE_WINDOW_MIN = 25;     // a vote this recent means the sitting is live
const OPENING_GRACE_MIN = 30;   // just after the scheduled start, before the first vote
const DONE_WINDOW_HOURS = 3;    // how long the result of a finished sitting stays on screen

async function tric(path: string, params: Record<string, string | number>) {
  const url = new URL(path, API);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, String(v));
  const res = await fetch(url, { signal: AbortSignal.timeout(8_000) });
  if (!res.ok) throw new Error(`Tricoteuses ${res.status} for ${url.pathname}`);
  const body = await res.json();
  return body.data ?? body;
}

export interface SeanceVote {
  id: string;
  number: number;
  title: string;
  at: string;
  pour: number;
  contre: number;
  abstentions: number;
  adopted: boolean;
}

export interface SeancePayload {
  state: "upcoming" | "live" | "done";
  title: string;
  startsAt: string;
  /** The texts on the agenda, in order. */
  agenda: string[];
  /** The text being discussed (live and done), by its plain title when we follow it. */
  current?: { uid: string; title: string };
  votes: SeanceVote[];
  votesCount: number;
  adoptedCount: number;
  rejectedCount: number;
  liveUrl: string;
  updatedAt: string;
}

const clean = (s: string) => s.replace(/\s+/g, " ").replace(/[.;\s]+$/, "").trim();

/** "Discussion de la proposition de loi, adoptée par le Sénat…; Questions au Gouvernement" → one entry each. */
function agendaItems(objet: string | null | undefined): string[] {
  return (objet ?? "")
    .split(/;|\n/)
    .map(clean)
    .filter((s) => s.length > 3)
    .slice(0, 6);
}

function adopted(s: any): boolean {
  const required = Number(s.nbrSuffragesRequis);
  return Number.isFinite(required) && required > 0 ? s.pour >= required : s.pour > s.contre;
}

export async function currentSeance(now = new Date()): Promise<SeancePayload | null> {
  const dayAgo = new Date(now.getTime() - 24 * 3600 * 1000).toISOString();
  const weekAhead = new Date(now.getTime() + 7 * 24 * 3600 * 1000).toISOString();
  const [seances, scrutins] = await Promise.all([
    tric("/reunions/json", {
      xsiType: "seance_type", chambre: "AN", sort: "timestampDebut.asc", perPage: 60,
      "timestampDebut.gte": dayAgo, "timestampDebut.lte": weekAhead,
    }),
    tric("/scrutins/json", { chambre: "AN", sort: "numero.desc", perPage: 40, "dateScrutin.gte": dayAgo.slice(0, 10) }),
  ]);

  const sittings = (seances as any[]).filter((s) => s.etat !== "Annulé" && s.timestampDebut);
  const startOf = (s: any) => new Date(s.timestampDebut).getTime();
  const nowMs = now.getTime();
  const past = (scrutins as any[]).filter((s) => new Date(s.datePremierAjout).getTime() <= nowMs);
  const latest = past[0];
  const latestAt = latest ? new Date(latest.datePremierAjout).getTime() : 0;
  const sinceLastVote = (nowMs - latestAt) / 60000;

  // The sitting a vote belongs to: by reference, else the last one that had started when it happened.
  const sittingOf = (scrutin: any) =>
    sittings.find((s) => s.uid === scrutin.seanceRefUid) ??
    [...sittings].reverse().find((s) => startOf(s) <= new Date(scrutin.datePremierAjout).getTime()) ??
    null;

  const live = latest && sinceLastVote <= LIVE_WINDOW_MIN;
  const opening = sittings.find((s) => nowMs >= startOf(s) && nowMs < startOf(s) + OPENING_GRACE_MIN * 60000 && s.etat !== "Terminé");
  const next = sittings.find((s) => startOf(s) > nowMs && s.etat !== "Terminé");

  let state: SeancePayload["state"] | null = null;
  let sitting: any = null;
  if (live) { state = "live"; sitting = sittingOf(latest); }
  else if (opening) { state = "live"; sitting = opening; }
  else if (latest && sinceLastVote <= DONE_WINDOW_HOURS * 60 && !(next && startOf(next) - nowMs < 90 * 60000)) { state = "done"; sitting = sittingOf(latest); }
  else if (next) { state = "upcoming"; sitting = next; }
  if (!state || !sitting) return null;

  const mine = state === "upcoming"
    ? []
    : past.filter((s) => sittingOf(s)?.uid === sitting.uid);
  const votes: SeanceVote[] = mine.slice(0, 40).map((s) => ({
    id: s.uid, number: Number(s.numero), title: clean(s.titre ?? s.objet?.libelle ?? ""), at: s.datePremierAjout,
    pour: s.pour ?? 0, contre: s.contre ?? 0, abstentions: s.abstentions ?? 0, adopted: adopted(s),
  }));

  let current: SeancePayload["current"];
  const dossierUid = mine[0]?.dossierRefUid;
  if (dossierUid) {
    // A missing title must never hide the sitting itself.
    try {
      const { rows } = await pool.query("SELECT uid, COALESCE(short_title, plain_title, title) AS title FROM laws WHERE uid = $1", [dossierUid]);
      if (rows[0]) current = { uid: rows[0].uid, title: rows[0].title };
    } catch (e) {
      console.error("seance title lookup failed:", e);
    }
  }

  return {
    state,
    title: sitting.titre ?? "Séance",
    startsAt: sitting.timestampDebut,
    agenda: agendaItems(sitting.objet),
    current,
    votes,
    votesCount: mine.length,
    adoptedCount: mine.filter(adopted).length,
    rejectedCount: mine.filter((s) => !adopted(s)).length,
    liveUrl: "https://videos.assemblee-nationale.fr/direct.php",
    updatedAt: now.toISOString(),
  };
}
