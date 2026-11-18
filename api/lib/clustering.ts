// Story building: which articles are about the same news event.
//
// The old method linked any two articles that looked a bit alike and then took every chain of links as one story
// (single linkage). One article about Le Pen's pensions plan and the 2027 race, another about the race and Trump,
// a third about Trump and Nvidia... and one "story" ended up holding 167 unrelated articles. This module replaces it
// with the approach used by news-stream clustering systems (centroid / average linkage over TF-IDF, with entities
// and a time window):
//
//   1. Text: titles count twice as much as excerpts; French elisions ("l'Assemblée") are split, plurals folded, and
//      each outlet's boilerplate ("Lire aussi", its own name...) is removed from its excerpts.
//   2. Entities: names as whole phrases ("Jensen Huang"), plus the surname alone, each weighted by how rare it is in
//      the batch: "Macron" or "Trump" alone prove nothing, "Jensen Huang" does.
//   3. Two articles are candidates only if they come from different outlets, were published within 48 h of each
//      other, and either read alike or share rare names backed by some textual overlap.
//   4. Candidates are merged strongest first, and two groups only become one when their centres (the average of
//      their articles) are themselves similar: a chain of weak links can no longer glue two subjects together.
//   5. A last pass removes any article that is not close to the rest of its group.
//
// Everything here is pure (no database), so it can be tested on real feeds offline.

export interface ClusterDoc {
  id: string;
  title: string;
  summary: string | null;
  publishedAt: number;
  sourceId: string;
}

/** A sparse, L2-normalised TF-IDF vector. */
export type Vec = Map<string, number>;

export const THRESHOLDS = {
  /** Two articles read alike: enough on its own to link them. */
  text: 0.3,
  /** Weaker textual overlap, accepted only with shared rare names. */
  entityText: 0.14,
  /** Summed rarity of the shared names needed on that path (≈ two uncommon names, or one very rare one). */
  entityWeight: 5.5,
  /** Two groups merge only when their centres are this similar. */
  merge: 0.24,
  /** Second pass: two finished groups about the same event (close centres and a shared rare name) become one. */
  groupMerge: 0.32,
  /** An article stays in its group only if it is this similar to the centre of the other articles. */
  member: 0.14,
  /** Most published hours apart for two articles to be linked directly. */
  maxHoursApart: 48,
  /** Joining an existing story: similarity to the story's centre. */
  story: 0.36,
  /** Without any shared name, joining an existing story needs a closer match. */
  storyNoEntity: 0.46,
};

const STOPWORDS = new Set([
  // French
  "les", "des", "une", "dans", "sur", "sous", "avec", "sans", "pour", "par", "vers", "chez", "contre", "entre",
  "pendant", "selon", "malgre", "depuis", "avant", "apres", "plus", "moins", "tres", "trop", "assez", "peu", "mais",
  "donc", "car", "cette", "ces", "cet", "son", "ses", "sa", "leur", "leurs", "notre", "votre", "nos", "vos", "elle",
  "elles", "ils", "nous", "vous", "lui", "est", "sont", "ete", "etre", "avoir", "fait", "faire", "ont", "aux", "qui",
  "que", "quoi", "dont", "comme", "tout", "tous", "toute", "toutes", "aussi", "encore", "deja", "ainsi", "alors",
  "quand", "comment", "pourquoi", "mme", "selon", "face", "veut", "peut", "doit", "font", "dit", "dire", "va", "vont",
  "etait", "sera", "seront", "fois", "jour", "jours", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi",
  "dimanche", "hier", "demain", "aujourd", "hui", "direct", "video", "photos", "photo", "info", "infos", "lire",
  "article", "abonnes", "exclusif", "exclusive", "ans", "an", "pres", "heure", "heures", "minute", "minutes",
  // English
  "the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her", "was", "one", "our", "out",
  "has", "him", "his", "how", "its", "may", "new", "now", "old", "see", "two", "way", "who", "did", "get", "got",
  "let", "put", "say", "she", "too", "use", "that", "this", "with", "have", "from", "they", "will", "would",
  "there", "their", "what", "about", "which", "when", "make", "like", "time", "just", "into", "over", "also",
  "after", "before", "than", "then", "them", "these", "those", "been", "more", "most", "some", "such", "only",
  "other", "could", "should", "where", "while", "says", "said", "amid", "news", "live", "update", "updates",
]);

/** Capitalised words that are names of nothing in particular. */
const ENTITY_STOPWORDS = new Set([
  "le", "la", "les", "un", "une", "des", "ce", "cette", "apres", "avant", "comment", "pourquoi", "quand", "video",
  "direct", "en", "live", "exclusif", "info", "infos", "edito", "tribune", "analyse", "temoignage", "interview",
  "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche", "janvier", "fevrier", "mars", "avril",
  "mai", "juin", "juillet", "aout", "septembre", "octobre", "novembre", "decembre", "france", "francais",
  "francaise", "the", "this", "how", "why", "what", "when", "watch", "breaking", "news", "update", "opinion",
]);

export function fold(text: string): string {
  return text.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "");
}

/** Light French/English stemming: plurals and the commonest inflections, enough to match "élection"/"élections". */
function stem(word: string): string {
  if (word.length > 5 && word.endsWith("aux")) return word.slice(0, -3) + "al";
  if (word.length > 4 && (word.endsWith("s") || word.endsWith("x"))) word = word.slice(0, -1);
  if (word.length > 5 && word.endsWith("e")) word = word.slice(0, -1);
  return word;
}

/** Words that carry meaning: split on anything that is not a letter or digit (so "l'Assemblée" gives "assemblee"). */
export function tokens(text: string): string[] {
  const out: string[] = [];
  for (const raw of fold(text).split(/[^a-z0-9]+/)) {
    if (raw.length < 3 || STOPWORDS.has(raw)) continue;
    if (/^\d+$/.test(raw) && raw.length !== 4) continue; // keep years, drop other numbers
    out.push(stem(raw));
  }
  return out;
}

/**
 * Names in a headline: runs of capitalised words (punctuation ends a run), kept as whole phrases, plus the last word
 * of each multi-word name so "Jensen Huang" and "Huang" match. Acronyms always count. The first word of a headline
 * is capitalised anyway, so it only counts when `known` says it is a name elsewhere in the batch ("Trump says…").
 */
export function entities(title: string, known?: Set<string>): string[] {
  const out = new Set<string>();
  let run: string[] = [];
  const flush = () => {
    const names = run.map((w) => fold(w)).filter((w) => w.length >= 3 && !ENTITY_STOPWORDS.has(w));
    if (names.length) {
      out.add(names.join(" "));
      if (names.length > 1) out.add(names[names.length - 1]);
    }
    run = [];
  };
  const parts = title.split(/(\s+|[«»"“”()[\]:;,!?….])/).filter((p) => p && !/^\s+$/.test(p));
  let index = 0;
  for (const part of parts) {
    if (/^[«»"“”()[\]:;,!?….]$/.test(part)) { flush(); continue; }
    const clean = part.replace(/^[^A-Za-zÀ-ÿ0-9]+|[^A-Za-zÀ-ÿ0-9]+$/g, "").replace(/^(?:[ldjnmstc]|qu)['’]/i, "");
    const acronym = clean.length >= 2 && /^[A-ZÀ-Ý0-9]+$/.test(clean) && /[A-Z]/.test(clean);
    const capitalised = /^[A-ZÀ-Ý][a-zà-ÿ'’-]+$/.test(clean);
    const first = index === 0;
    index++;
    if (acronym || (capitalised && (!first || known?.has(fold(clean))))) run.push(clean);
    else flush();
  }
  flush();
  return [...out];
}

/** Words written with a capital somewhere other than at the start of a headline: names, for this batch. */
export function nameVocabulary(titles: string[]): Set<string> {
  const known = new Set<string>();
  for (const title of titles) for (const name of entities(title)) for (const w of name.split(" ")) known.add(w);
  return known;
}

/**
 * A headline's section label, the part before the colon when it is short ("Guerre en Ukraine : …",
 * "Présidentielle 2027 : …"). Shared by dozens of unrelated headlines, so it must not weigh like the headline itself.
 */
export function rubric(title: string): { label: string; rest: string } | null {
  const m = title.match(/^\s*([^:«»"“”]{2,60}?)\s*:\s+(.+)$/);
  if (!m || m[1].split(/\s+/).length > 6) return null;
  return { label: fold(m[1]).replace(/[^a-z0-9 ]+/g, " ").replace(/\s+/g, " ").trim(), rest: m[2] };
}

export class Vectorizer {
  private idf = new Map<string, number>();
  private boilerplate = new Map<string, Set<string>>();
  /** Section labels used by several headlines in the batch. */
  private rubrics = new Set<string>();
  readonly docCount: number;

  constructor(docs: ClusterDoc[]) {
    const labels = new Map<string, number>();
    for (const d of docs) {
      const r = rubric(d.title);
      if (r) labels.set(r.label, (labels.get(r.label) ?? 0) + 1);
    }
    for (const [label, count] of labels) if (count >= 4) this.rubrics.add(label);

    // Boilerplate: a word found in the excerpts of more than 40 % of an outlet's articles belongs to the outlet,
    // not to the news (its name, "Lire aussi", "abonnés"...).
    const bySource = new Map<string, ClusterDoc[]>();
    for (const d of docs) {
      const list = bySource.get(d.sourceId) ?? [];
      list.push(d);
      bySource.set(d.sourceId, list);
    }
    for (const [source, list] of bySource) {
      if (list.length < 6) continue;
      const counts = new Map<string, number>();
      for (const d of list) for (const t of new Set(tokens(d.summary ?? ""))) counts.set(t, (counts.get(t) ?? 0) + 1);
      const common = new Set([...counts].filter(([, c]) => c / list.length > 0.4).map(([t]) => t));
      if (common.size) this.boilerplate.set(source, common);
    }
    const df = new Map<string, number>();
    for (const d of docs) for (const t of new Set(this.terms(d).keys())) df.set(t, (df.get(t) ?? 0) + 1);
    this.docCount = docs.length;
    for (const [t, n] of df) this.idf.set(t, Math.log((docs.length + 1) / (n + 0.5)));
  }

  /**
   * Term counts of a document: title words twice, excerpt words once (minus the outlet's boilerplate). A recurring
   * section label in front of the title counts like excerpt text, not like the headline.
   */
  private terms(d: ClusterDoc): Map<string, number> {
    const counts = new Map<string, number>();
    const r = rubric(d.title);
    const isRubric = r !== null && this.rubrics.has(r.label);
    const headline = isRubric ? r!.rest : d.title;
    for (const t of tokens(headline)) counts.set(t, (counts.get(t) ?? 0) + 2);
    if (isRubric) for (const t of tokens(r!.label)) counts.set(t, (counts.get(t) ?? 0) + 0.5);
    const skip = this.boilerplate.get(d.sourceId);
    for (const t of tokens((d.summary ?? "").slice(0, 400))) if (!skip?.has(t)) counts.set(t, (counts.get(t) ?? 0) + 1);
    return counts;
  }

  vector(d: ClusterDoc): Vec {
    const v: Vec = new Map();
    let norm = 0;
    for (const [t, tf] of this.terms(d)) {
      const w = (tf >= 1 ? 1 + Math.log(tf) : tf) * (this.idf.get(t) ?? Math.log(this.docCount + 1));
      if (w <= 0) continue;
      v.set(t, w);
      norm += w * w;
    }
    norm = Math.sqrt(norm);
    if (norm > 0) for (const [t, w] of v) v.set(t, w / norm);
    return v;
  }

  /** How rare a word is across the batch; frequent words are worth little. */
  documentFrequency(term: string): number {
    const idf = this.idf.get(term);
    return idf === undefined ? 0 : (this.docCount + 1) / Math.exp(idf) - 0.5;
  }
}

export function cosine(a: Vec, b: Vec): number {
  const [small, large] = a.size <= b.size ? [a, b] : [b, a];
  let dot = 0;
  for (const [t, w] of small) {
    const x = large.get(t);
    if (x) dot += w * x;
  }
  return dot;
}

/** The normalised average of vectors: a group's centre. */
export function centroid(vectors: Vec[]): Vec {
  const sum: Vec = new Map();
  for (const v of vectors) for (const [t, w] of v) sum.set(t, (sum.get(t) ?? 0) + w);
  let norm = 0;
  for (const w of sum.values()) norm += w * w;
  norm = Math.sqrt(norm);
  if (norm > 0) for (const [t, w] of sum) sum.set(t, w / norm);
  return sum;
}

/** Rarity weights of names across a batch (the same idea as IDF, for names). */
export function entityWeights(lists: string[][]): (name: string) => number {
  const df = new Map<string, number>();
  for (const list of lists) for (const e of new Set(list)) df.set(e, (df.get(e) ?? 0) + 1);
  const n = lists.length;
  return (name) => Math.log((n + 1) / ((df.get(name) ?? 0) + 0.5));
}

/**
 * What the names two headlines share are worth: the sum of their rarities, but only when they share a full name
 * ("Jensen Huang") or at least two different names. A single shared word, such as a town, proves nothing.
 */
export function sharedWeight(a: Set<string>, b: Set<string>, weight: (name: string) => number): number {
  let total = 0;
  let count = 0;
  let fullName = false;
  for (const e of a) {
    if (!b.has(e)) continue;
    total += Math.max(weight(e), 0);
    count++;
    if (e.includes(" ")) fullName = true;
  }
  return fullName || count >= 2 ? total : 0;
}

export interface ClusterResult {
  /** Groups of document ids, each with articles from at least two outlets, best first. */
  clusters: string[][];
  /** Documents left on their own. */
  singletons: string[];
}

/** Groups the documents of one batch into stories. */
export function clusterDocs(docs: ClusterDoc[], vectorizer = new Vectorizer(docs), t = THRESHOLDS): ClusterResult {
  const n = docs.length;
  const vectors = docs.map((d) => vectorizer.vector(d));
  const known = nameVocabulary(docs.map((d) => d.title));
  const names = docs.map((d) => new Set(entities(d.title, known)));
  const nameWeight = entityWeights(names.map((s) => [...s]));

  // Candidates come from an inverted index: two articles can only be similar if they share a word that is not in
  // every other headline.
  const df = new Map<string, number>();
  for (const v of vectors) for (const term of v.keys()) df.set(term, (df.get(term) ?? 0) + 1);
  const maxPostings = Math.max(40, n * 0.05);
  const postings = new Map<string, number[]>();
  vectors.forEach((v, i) => {
    for (const term of v.keys()) {
      if ((df.get(term) ?? 0) > maxPostings) continue;
      const list = postings.get(term) ?? [];
      list.push(i);
      postings.set(term, list);
    }
  });
  const nameIndex = new Map<string, number[]>();
  names.forEach((set, i) => {
    for (const name of set) {
      const list = nameIndex.get(name) ?? [];
      list.push(i);
      nameIndex.set(name, list);
    }
  });

  const maxGap = t.maxHoursApart * 3600 * 1000;
  const edges: { i: number; j: number; score: number }[] = [];
  const seenWith = new Int32Array(n).fill(-1);
  for (let i = 0; i < n; i++) {
    const candidates: number[] = [];
    const collect = (list: number[] | undefined) => {
      if (!list) return;
      for (const j of list) if (j > i && seenWith[j] !== i) { seenWith[j] = i; candidates.push(j); }
    };
    for (const term of vectors[i].keys()) collect(postings.get(term));
    for (const name of names[i]) collect(nameIndex.get(name));
    for (const j of candidates) {
      if (docs[i].sourceId === docs[j].sourceId) continue;
      if (Math.abs(docs[i].publishedAt - docs[j].publishedAt) > maxGap) continue;
      const sim = cosine(vectors[i], vectors[j]);
      if (sim >= t.text) { edges.push({ i, j, score: sim }); continue; }
      if (sim >= t.entityText && sharedWeight(names[i], names[j], nameWeight) >= t.entityWeight) {
        edges.push({ i, j, score: sim });
      }
    }
  }
  edges.sort((a, b) => b.score - a.score);

  // Strongest links first; two groups merge only if their centres agree (centroid linkage, no chaining).
  const groupOf = Array.from({ length: n }, (_, i) => i);
  const members = new Map<number, number[]>(docs.map((_, i) => [i, [i]]));
  const sums = new Map<number, Vec>(vectors.map((v, i) => [i, new Map(v)]));
  const root = (i: number): number => (groupOf[i] === i ? i : (groupOf[i] = root(groupOf[i])));
  const normalised = (sum: Vec): Vec => {
    let norm = 0;
    for (const w of sum.values()) norm += w * w;
    norm = Math.sqrt(norm) || 1;
    return new Map([...sum].map(([k, w]) => [k, w / norm]));
  };
  for (const { i, j } of edges) {
    const a = root(i);
    const b = root(j);
    if (a === b) continue;
    const sa = sums.get(a)!;
    const sb = sums.get(b)!;
    // Single articles meeting through a strong link need no extra check; groups must agree as wholes.
    const bothSingle = members.get(a)!.length === 1 && members.get(b)!.length === 1;
    if (!bothSingle && cosine(normalised(sa), normalised(sb)) < t.merge) continue;
    const [big, small] = members.get(a)!.length >= members.get(b)!.length ? [a, b] : [b, a];
    groupOf[small] = big;
    members.get(big)!.push(...members.get(small)!);
    members.delete(small);
    const target = sums.get(big)!;
    for (const [k, w] of sums.get(small)!) target.set(k, (target.get(k) ?? 0) + w);
    sums.delete(small);
  }

  // Second pass: groups that ended up apart only because no single pair of their articles was close enough, but
  // whose centres agree and which share a rare name, are the same event.
  for (let changed = true; changed; ) {
    changed = false;
    const roots = [...members.keys()].filter((g) => members.get(g)!.length >= 2);
    const centres = new Map(roots.map((g) => [g, normalised(sums.get(g)!)]));
    const groupNames = new Map(roots.map((g) => [g, new Set(members.get(g)!.flatMap((i) => [...names[i]]))]));
    let best: { a: number; b: number; sim: number } | null = null;
    for (let x = 0; x < roots.length; x++) {
      for (let y = x + 1; y < roots.length; y++) {
        const a = roots[x];
        const b = roots[y];
        if (sharedWeight(groupNames.get(a)!, groupNames.get(b)!, nameWeight) < t.entityWeight) continue;
        const sim = cosine(centres.get(a)!, centres.get(b)!);
        if (sim >= t.groupMerge && (!best || sim > best.sim)) best = { a, b, sim };
      }
    }
    if (best) {
      const [big, small] = members.get(best.a)!.length >= members.get(best.b)!.length ? [best.a, best.b] : [best.b, best.a];
      groupOf[small] = big;
      members.get(big)!.push(...members.get(small)!);
      members.delete(small);
      const target = sums.get(big)!;
      for (const [k, w] of sums.get(small)!) target.set(k, (target.get(k) ?? 0) + w);
      sums.delete(small);
      changed = true;
    }
  }

  // Each article must be close to the rest of its group; the ones that are not leave it.
  const clusters: string[][] = [];
  const singletons: string[] = [];
  for (const group of members.values()) {
    let kept = group;
    if (group.length >= 3) {
      const sum = sums.get(root(group[0]))!;
      kept = group.filter((i) => {
        const others: Vec = new Map(sum);
        for (const [k, w] of vectors[i]) others.set(k, (others.get(k) ?? 0) - w);
        return cosine(vectors[i], normalised(others)) >= t.member;
      });
    }
    const outlets = new Set(kept.map((i) => docs[i].sourceId));
    if (kept.length >= 2 && outlets.size >= 2) clusters.push(kept.map((i) => docs[i].id));
    else singletons.push(...kept.map((i) => docs[i].id));
    for (const i of group) if (!kept.includes(i)) singletons.push(docs[i].id);
  }
  clusters.sort((a, b) => b.length - a.length);
  return { clusters, singletons };
}

/** The most typical article of a group: its headline names the story. */
export function medoid(ids: string[], vectorOf: (id: string) => Vec): string {
  const center = centroid(ids.map(vectorOf));
  let best = ids[0];
  let bestSim = -1;
  for (const id of ids) {
    const sim = cosine(vectorOf(id), center);
    if (sim > bestSim) { bestSim = sim; best = id; }
  }
  return best;
}

export interface StoryProfile {
  id: string;
  center: Vec;
  names: Set<string>;
  /** Latest publication time of its articles. */
  lastAt: number;
}

/**
 * The existing story a group (or a lone article) belongs to, if any: its centre must be close to the story's centre,
 * it must share at least one name with it (or be a much closer match), and the story must have moved in the last
 * two days. Stories in `exclude` are skipped (an article never goes back to a story it was just taken out of).
 * Returns the best such story.
 */
export function bestStory(
  center: Vec, names: Set<string>, at: number, stories: StoryProfile[], t = THRESHOLDS, exclude?: Set<string>
): { id: string; similarity: number } | null {
  let best: { id: string; similarity: number } | null = null;
  for (const story of stories) {
    if (exclude?.has(story.id)) continue;
    if (Math.abs(at - story.lastAt) > t.maxHoursApart * 3600 * 1000) continue;
    const sim = cosine(center, story.center);
    let sharesName = false;
    for (const n of names) if (story.names.has(n)) { sharesName = true; break; }
    const needed = sharesName ? t.story : t.storyNoEntity;
    if (sim >= needed && (!best || sim > best.similarity)) best = { id: story.id, similarity: sim };
  }
  return best;
}

/**
 * Articles of an existing story that do not belong in it. The story's own articles are grouped again with
 * `clusterDocs`: if they fall apart into several real subjects, only the
 * largest stays and the rest leave, except lone articles that are close to it. Then any article that shares almost
 * nothing with the others leaves too. Stories built by the old chaining method are cleaned up this way.
 */
export function strayArticles(docs: ClusterDoc[], vectorizer: Vectorizer, vectorOf: (id: string) => Vec, t = THRESHOLDS): string[] {
  if (docs.length < 3) return [];
  let kept = docs.map((d) => d.id);
  if (docs.length >= 6) {
    const { clusters, singletons } = clusterDocs(docs, vectorizer, t);
    if (clusters.length >= 2) {
      const main = clusters[0];
      const center = centroid(main.map(vectorOf));
      kept = [...main, ...singletons.filter((id) => cosine(vectorOf(id), center) >= t.member)];
    }
  }
  const set = new Set(kept);
  const stray = docs.map((d) => d.id).filter((id) => !set.has(id));
  return [...stray, ...outliers(kept, vectorOf)];
}

/**
 * Articles of an existing story that do not belong in it: each article is compared with the centre of the others,
 * and the ones that share almost nothing with them are returned (only for stories of three articles or more).
 */
export function outliers(articleIds: string[], vectorOf: (id: string) => Vec, minimum = 0.08): string[] {
  if (articleIds.length < 3) return [];
  const vectors = articleIds.map(vectorOf);
  const sum: Vec = new Map();
  for (const v of vectors) for (const [k, w] of v) sum.set(k, (sum.get(k) ?? 0) + w);
  return articleIds.filter((_, i) => {
    const others: Vec = new Map(sum);
    for (const [k, w] of vectors[i]) others.set(k, (others.get(k) ?? 0) - w);
    let norm = 0;
    for (const w of others.values()) norm += w * w;
    norm = Math.sqrt(norm) || 1;
    let dot = 0;
    for (const [k, w] of vectors[i]) dot += w * ((others.get(k) ?? 0) / norm);
    return dot < minimum;
  });
}
