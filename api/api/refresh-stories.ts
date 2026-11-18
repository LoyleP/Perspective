// @ts-nocheck
import { pool } from "../lib/db.js";
import { topicTags } from "../lib/topics.js";
import { writeBriefs } from "../lib/briefs.js";
import { buildEditionIfDue } from "../lib/editions.js";
import { sendPendingPush } from "../lib/push.js";
import {
  bestStory, centroid, clusterDocs, entities, medoid, nameVocabulary, strayArticles, Vectorizer,
  type ClusterDoc, type StoryProfile, type Vec,
} from "../lib/clustering.js";

// ── Constants ─────────────────────────────────────────────────────────────────

// Articles still without a story are reconsidered while they are this recent.
const WINDOW_HOURS = 72;
// Stories that moved this recently can take new articles, and are checked for articles that do not belong.
const CROSS_CYCLE_HOURS = 48;
const BATCH_SIZE = 50;
const MAX_ARTICLES_PER_RUN = 4000;

// ── Types ─────────────────────────────────────────────────────────────────────

interface Source {
  id: string;
  name: string;
  rss_url: string;
}

interface RawArticle {
  source_id: string;
  title: string;
  url: string;
  summary: string | null;
  image_url: string | null;
  /** Possible covers, best first; checked against their real pixel size before saving. */
  image_candidates?: string[];
  published_at: string;
  fetched_at: string;
  story_id: string | null;
}

// ── RSS Parsing ───────────────────────────────────────────────────────────────

function decodeEntities(s: string): string {
  return s
    .replace(/&#x([0-9a-fA-F]+);/g, (_, h) =>
      String.fromCodePoint(parseInt(h, 16))
    )
    .replace(/&#([0-9]+);/g, (_, d) =>
      String.fromCodePoint(parseInt(d, 10))
    )
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&nbsp;/g, " ");
}

function cdata(s: string): string {
  return decodeEntities(
    s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1").trim()
  );
}

function getTag(xml: string, name: string): string | null {
  const m = xml.match(
    new RegExp(`<${name}[^>]*>([\\s\\S]*?)<\\/${name}>`, "i")
  );
  return m ? cdata(m[1]).trim() || null : null;
}

function getAttr(xml: string, tag: string, attr: string): string | null {
  const m = xml.match(
    new RegExp(`<${tag}[^>]*\\s${attr}=["']([^"']+)["']`, "i")
  );
  return m ? m[1] : null;
}

/** A cover fills the screen width on a 3x phone: under this many pixels it looks soft. */
const MIN_COVER_WIDTH = 900;
const MIN_COVER_HEIGHT = 450;

/** False for images that are clearly too small or not photos (thumbnails, logos, icons, svg/gif). */
function isCoverQuality(url: string, width: number | null): boolean {
  if (!/^https?:\/\//i.test(url)) return false;
  if (width !== null && width < MIN_COVER_WIDTH) return false;
  const lower = url.toLowerCase();
  if (/\.(svg|gif|ico)(\?|$)/.test(lower)) return false;
  if (/(thumb|thumbnail|small|icon|logo|avatar|sprite|placeholder|default|pixel)/.test(lower)) return false;
  const size = lower.match(/[-_/](\d{2,4})x(\d{2,4})(?=[-_./?]|$)/);
  if (size && Number(size[1]) < MIN_COVER_WIDTH) return false;
  const q = lower.match(/[?&](?:w|width)=(\d{2,4})(?=&|$)/);
  if (q && Number(q[1]) < MIN_COVER_WIDTH) return false;
  return true;
}

/** The sharpest usable picture of an RSS item: the widest of its media tags that passes the checks. */
function pickImages(item: string): string[] {
  const candidates: { url: string; width: number | null }[] = [];
  for (const tag of item.match(/<(?:media:content|media:thumbnail|enclosure)\b[^>]*>/gi) ?? []) {
    const url = tag.match(/\burl=["']([^"']+)["']/i)?.[1];
    if (!url) continue;
    const type = tag.match(/\btype=["']([^"']+)["']/i)?.[1];
    const medium = tag.match(/\bmedium=["']([^"']+)["']/i)?.[1];
    if ((type && !type.startsWith("image")) || (medium && medium !== "image")) continue;
    const w = tag.match(/\bwidth=["'](\d+)["']/i)?.[1];
    const width = w ? Number(w) : null;
    if (isCoverQuality(decodeEntities(url), width)) candidates.push({ url: decodeEntities(url), width });
  }
  candidates.sort((a, b) => (b.width ?? 0) - (a.width ?? 0));
  return candidates.map((c) => c.url);
}

function isoDate(s: string | null): string {
  if (!s) return new Date().toISOString();
  try {
    return new Date(s).toISOString();
  } catch {
    return new Date().toISOString();
  }
}

function parseRSS(xml: string, sourceId: string): RawArticle[] {
  const isAtom = xml.includes("<feed") && xml.includes("<entry");
  const pattern = isAtom
    ? /<entry[\s>][\s\S]*?<\/entry>/g
    : /<item[\s>][\s\S]*?<\/item>/g;
  const now = new Date().toISOString();
  const out: RawArticle[] = [];

  for (const item of xml.match(pattern) ?? []) {
    const title = getTag(item, "title");
    if (!title || title.length < 5) continue;

    let url = isAtom
      ? (getAttr(item, "link", "href") ?? getTag(item, "link"))
      : (getTag(item, "link") ?? getTag(item, "guid"));
    if (!url?.startsWith("http")) continue;

    try {
      const u = new URL(url);
      url = `${u.origin}${u.pathname}`;
    } catch {
      /* keep as-is */
    }

    const rawSummary =
      getTag(item, "description") ??
      getTag(item, "content:encoded") ??
      getTag(item, "summary");
    const summary = rawSummary
      ? rawSummary
          .replace(/<[^>]+>/g, " ")
          .replace(/\s+/g, " ")
          .trim()
          .slice(0, 500) || null
      : null;

    const images = pickImages(item);

    out.push({
      source_id: sourceId,
      title: title.slice(0, 500),
      url,
      summary,
      image_url: images[0] ?? null,
      image_candidates: images.slice(0, 3),
      published_at: isoDate(
        getTag(item, "pubDate") ??
          getTag(item, "published") ??
          getTag(item, "updated")
      ),
      fetched_at: now,
      story_id: null,
    });
  }
  return out;
}

// ── Helpers ───────────────────────────────────────────────────────────────────

function batchArray<T>(array: T[], size: number): T[][] {
  const batches: T[][] = [];
  for (let i = 0; i < array.length; i += size) {
    batches.push(array.slice(i, i + size));
  }
  return batches;
}

// ── Cover image checks ────────────────────────────────────────────────────────

/** Pixel size read from the first bytes of a JPEG, PNG or WebP file. */
function imageSize(b: Uint8Array): { width: number; height: number } | null {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength);
  if (b.length > 24 && b[0] === 0x89 && b[1] === 0x50) {
    return { width: v.getUint32(16), height: v.getUint32(20) };
  }
  if (b.length > 4 && b[0] === 0xff && b[1] === 0xd8) {
    let i = 2;
    while (i + 9 < b.length) {
      if (b[i] !== 0xff) { i++; continue; }
      const marker = b[i + 1];
      if (marker === 0xff) { i++; continue; }
      if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker)) {
        return { height: v.getUint16(i + 5), width: v.getUint16(i + 7) };
      }
      i += 2 + v.getUint16(i + 2);
    }
    return null;
  }
  if (b.length > 30 && b[0] === 0x52 && b[8] === 0x57) {
    const kind = String.fromCharCode(b[12], b[13], b[14], b[15]);
    if (kind === "VP8X") {
      return { width: 1 + (b[24] | (b[25] << 8) | (b[26] << 16)), height: 1 + (b[27] | (b[28] << 8) | (b[29] << 16)) };
    }
    if (kind === "VP8 ") {
      return { width: v.getUint16(26, true) & 0x3fff, height: v.getUint16(28, true) & 0x3fff };
    }
    if (kind === "VP8L") {
      const bits = v.getUint32(21, true);
      return { width: 1 + (bits & 0x3fff), height: 1 + ((bits >> 14) & 0x3fff) };
    }
  }
  return null;
}

/** Downloads just the start of the image and measures it; null when it can't be read. */
async function measureImage(url: string): Promise<{ width: number; height: number } | null> {
  try {
    const res = await fetch(url, {
      headers: { "User-Agent": "Mozilla/5.0", Range: "bytes=0-131071" },
      signal: AbortSignal.timeout(5_000),
    });
    if (!res.ok || !res.body) return null;
    const chunks: Uint8Array[] = [];
    let total = 0;
    const reader = res.body.getReader();
    while (total < 131072) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      total += value.length;
    }
    reader.cancel().catch(() => {});
    const bytes = new Uint8Array(total);
    let at = 0;
    for (const c of chunks) { bytes.set(c, at); at += c.length; }
    return imageSize(bytes);
  } catch {
    return null;
  }
}

/** Keeps a cover only when its real size is at least MIN_COVER_WIDTH x MIN_COVER_HEIGHT, trying each candidate. */
async function verifyCovers(articles: RawArticle[]): Promise<void> {
  const queue = articles.filter((a) => a.image_candidates?.length);
  for (const a of articles) if (!a.image_candidates?.length) a.image_url = null;
  const worker = async () => {
    for (let a = queue.pop(); a; a = queue.pop()) {
      a.image_url = null;
      for (const url of a.image_candidates ?? []) {
        const size = await measureImage(url);
        if (size && size.width >= MIN_COVER_WIDTH && size.height >= MIN_COVER_HEIGHT) {
          a.image_url = url;
          break;
        }
      }
    }
  };
  await Promise.all(Array.from({ length: 8 }, worker));
}

// ── Phase 1: RSS Ingest ───────────────────────────────────────────────────────

async function ingestRSS(): Promise<{ new_articles: number; log: { source: string; count: number; error?: string }[] }> {
  const { rows: sources } = await pool.query(
    "SELECT id, name, rss_url FROM sources WHERE is_active"
  );

  const fetched: RawArticle[] = [];
  const log: { source: string; count: number; error?: string }[] = [];

  await Promise.allSettled(
    (sources as Source[]).map(async (src) => {
      try {
        const res = await fetch(src.rss_url, {
          headers: { "User-Agent": "Mozilla/5.0" },
          signal: AbortSignal.timeout(10_000),
        });
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        const items = parseRSS(await res.text(), src.id);
        fetched.push(...items);
        log.push({ source: src.name, count: items.length });
      } catch (err) {
        log.push({ source: src.name, count: 0, error: String(err) });
      }
    })
  );

  if (!fetched.length) {
    return { new_articles: 0, log };
  }

  const { rows: existing } = await pool.query(
    "SELECT url FROM articles WHERE url = ANY($1::text[])",
    [fetched.map((a) => a.url)]
  );
  const knownUrls = new Set(existing.map((r: { url: string }) => r.url));

  const seenUrls = new Map<string, RawArticle>();
  for (const a of fetched) {
    if (!knownUrls.has(a.url) && !seenUrls.has(a.url)) {
      seenUrls.set(a.url, a);
    }
  }
  const newArts = [...seenUrls.values()];

  if (!newArts.length) {
    return { new_articles: 0, log };
  }

  await verifyCovers(newArts);

  for (const batch of batchArray(newArts, 200)) {
    await pool.query(
      `INSERT INTO articles (source_id, title, url, summary, image_url, published_at, fetched_at)
       SELECT source_id, title, url, summary, image_url, published_at, fetched_at
         FROM jsonb_to_recordset($1::jsonb) AS t(source_id uuid, title text, url text, summary text,
              image_url text, published_at timestamptz, fetched_at timestamptz)
       ON CONFLICT (url) DO NOTHING`,
      [JSON.stringify(batch)]
    );
  }

  return { new_articles: newArts.length, log };
}

// ── Phase 2: Clustering ──────────────────────────────────────────────────────

async function clusterStories(): Promise<{
  articles_processed: number;
  valid_clusters: number;
  articles_assigned: number;
  singletons: number;
  attached_to_existing?: number;
  merged_into_existing?: number;
  detached_outliers?: number;
}> {
  const cycleId = new Date().toISOString();
  const recentSince = new Date(Date.now() - CROSS_CYCLE_HOURS * 60 * 60 * 1000).toISOString();

  const { rows: articles } = await pool.query(
    `SELECT id, title, summary, published_at, source_id FROM articles
      WHERE story_id IS NULL AND published_at >= $1
      ORDER BY published_at DESC LIMIT $2`,
    [new Date(Date.now() - WINDOW_HOURS * 60 * 60 * 1000).toISOString(), MAX_ARTICLES_PER_RUN]
  );

  // The articles of the stories that moved in the last two days: new articles may belong to them, and they are
  // checked for articles that do not belong (see "outliers" below).
  const { rows: storyArticles } = await pool.query(
    `SELECT a.id, a.title, a.summary, a.published_at, a.source_id, a.story_id, a.is_primary
       FROM articles a JOIN stories s ON s.id = a.story_id
      WHERE s.last_updated_at >= $1`,
    [recentSince]
  );
  if (articles.length === 0 && storyArticles.length === 0) {
    return { articles_processed: 0, valid_clusters: 0, articles_assigned: 0, singletons: 0 };
  }

  const toDoc = (a: any): ClusterDoc => ({
    id: a.id, title: a.title, summary: a.summary, publishedAt: new Date(a.published_at).getTime(), sourceId: a.source_id,
  });
  const batchDocs = articles.map(toDoc);
  const storyDocs = storyArticles.map(toDoc);
  // One vocabulary for both, so word rarities and names mean the same thing on each side.
  const vectorizer = new Vectorizer([...batchDocs, ...storyDocs]);
  const known = nameVocabulary([...batchDocs, ...storyDocs].map((d) => d.title));
  const vectors = new Map<string, Vec>();
  const vectorOf = (id: string) => vectors.get(id)!;
  for (const d of [...batchDocs, ...storyDocs]) vectors.set(d.id, vectorizer.vector(d));
  const namesOf = new Map<string, string[]>();
  for (const d of [...batchDocs, ...storyDocs]) namesOf.set(d.id, entities(d.title, known));

  // 1. Existing stories: drop the articles that do not belong (the old grouping chained unrelated subjects), then
  //    describe each story by its centre, its names and when it last moved.
  const byStory = new Map<string, any[]>();
  for (const a of storyArticles) {
    const list = byStory.get(a.story_id) ?? [];
    list.push(a);
    byStory.set(a.story_id, list);
  }
  const detached: string[] = [];
  const profiles: StoryProfile[] = [];
  for (const [storyId, list] of byStory) {
    const ids = list.map((a) => a.id);
    const bad = new Set(strayArticles(list.map(toDoc), vectorizer, vectorOf));
    // Never empty a story completely: if nothing holds together, leave it as it is.
    const kept = bad.size < ids.length ? ids.filter((id) => !bad.has(id)) : ids;
    if (kept.length < ids.length) detached.push(...ids.filter((id) => !kept.includes(id)));
    const keptRows = list.filter((a) => kept.includes(a.id));
    profiles.push({
      id: storyId,
      center: centroid(kept.map(vectorOf)),
      names: new Set(kept.flatMap((id) => namesOf.get(id) ?? [])),
      lastAt: Math.max(...keptRows.map((a) => new Date(a.published_at).getTime())),
    });
  }
  const detachedSet = new Set(detached);
  const primarySources = new Map<string, Set<string>>();
  for (const a of storyArticles) {
    if (!a.is_primary || detachedSet.has(a.id)) continue;
    const set = primarySources.get(a.story_id) ?? new Set<string>();
    set.add(a.source_id);
    primarySources.set(a.story_id, set);
  }

  // 2. Group the new articles, with the ones just taken out of a story they did not belong to (they can join any
  //    story but that one).
  const leftStory = new Map<string, string>();
  for (const a of storyArticles) if (detachedSet.has(a.id)) { batchDocs.push(toDoc(a)); leftStory.set(a.id, a.story_id); }
  const excludedFor = (ids: string[]) => new Set(ids.map((id) => leftStory.get(id)).filter(Boolean) as string[]);
  const { clusters, singletons } = clusterDocs(batchDocs, vectorizer);
  const docById = new Map(batchDocs.map((d) => [d.id, d]));

  const newStoryIds: string[] = [];
  const assignments: { articleId: string; storyId: string; isPrimary: boolean }[] = [];
  const assign = (storyId: string, ids: string[]) => {
    const seen = primarySources.get(storyId) ?? new Set<string>();
    primarySources.set(storyId, seen);
    // The earliest article of each outlet is its primary one in the story.
    for (const id of [...ids].sort((x, y) => docById.get(x)!.publishedAt - docById.get(y)!.publishedAt)) {
      const source = docById.get(id)!.sourceId;
      const isPrimary = !seen.has(source);
      if (isPrimary) seen.add(source);
      assignments.push({ articleId: id, storyId, isPrimary });
    }
  };

  let mergedIntoExisting = 0;
  for (const ids of clusters) {
    const center = centroid(ids.map(vectorOf));
    const names = new Set(ids.flatMap((id) => namesOf.get(id) ?? []));
    const at = Math.max(...ids.map((id) => docById.get(id)!.publishedAt));
    const match = bestStory(center, names, at, profiles, undefined, excludedFor(ids));
    if (match) {
      mergedIntoExisting++;
      await pool.query("UPDATE stories SET last_updated_at = now() WHERE id = $1", [match.id]);
      assign(match.id, ids);
      continue;
    }
    // A new story, named after its most typical article.
    const lead = docById.get(medoid(ids, vectorOf))!;
    const headline = lead.title.slice(0, 120);
    const firstPublished = new Date(Math.min(...ids.map((id) => docById.get(id)!.publishedAt))).toISOString();
    const { rows: [story] } = await pool.query(
      `INSERT INTO stories (title, cycle_id, first_published_at, last_updated_at, topic_tags)
       VALUES ($1, $2, $3, now(), $4) RETURNING id`,
      [headline, cycleId, firstPublished, topicTags(headline, ...ids.slice(0, 5).map((id) => docById.get(id)!.title))]
    );
    newStoryIds.push(story.id);
    profiles.push({ id: story.id, center, names, lastAt: at });
    assign(story.id, ids);
  }

  // 3. Lone articles join an existing story only when they are close to its centre and share a name with it.
  const attached = new Set<string>();
  for (const id of singletons) {
    const doc = docById.get(id)!;
    const match = bestStory(vectorOf(id), new Set(namesOf.get(id) ?? []), doc.publishedAt, profiles, undefined, excludedFor([id]));
    if (!match) continue;
    assign(match.id, [id]);
    attached.add(id);
  }

  // 4. Articles that did not belong to their story leave it; each outlet keeps one primary article per story.
  if (detached.length > 0) {
    await pool.query(
      "UPDATE articles SET story_id = NULL, is_primary = false, clustered_at = now() WHERE id = ANY($1::uuid[])",
      [detached]
    );
    await renameReshapedStories(byStory, detachedSet, vectorOf);
    const affected = [...new Set(storyArticles.filter((a) => detachedSet.has(a.id)).map((a) => a.story_id))];
    await pool.query(
      `UPDATE articles a SET is_primary = true
         FROM (SELECT DISTINCT ON (story_id, source_id) id FROM articles
                WHERE story_id = ANY($1::uuid[])
                ORDER BY story_id, source_id, is_primary DESC, published_at ASC) p
        WHERE a.id = p.id AND NOT a.is_primary`,
      [affected]
    );
  }

  const entitiesMap = namesOf;
  const singletonIds = singletons;
  const validClusters = clusters;

  for (const assignmentBatch of batchArray(assignments, BATCH_SIZE)) {
    await Promise.all(
      assignmentBatch.map(({ articleId, storyId, isPrimary }) =>
        pool.query(
          `UPDATE articles SET story_id = $2, clustered_at = now(), entities = $3::text[], is_primary = $4
            WHERE id = $1`,
          [articleId, storyId, entitiesMap.get(articleId) ?? [], isPrimary]
        )
      )
    );
  }

  // A story's "last updated" is when its newest article was published, not when we merged it.
  const touched = [...new Set(assignments.map((a) => a.storyId))];
  if (touched.length > 0) {
    await pool.query(
      `UPDATE stories s SET last_updated_at = m.latest
         FROM (SELECT story_id, max(published_at) AS latest FROM articles
                WHERE story_id = ANY($1::uuid[]) GROUP BY story_id) m
        WHERE s.id = m.story_id`,
      [touched]
    );
  }

  // Mark lone articles as seen (they stay unclustered and are retried while inside the window).
  const unseen = singletonIds.filter((id) => !attached.has(id));
  if (unseen.length > 0) {
    await pool.query("UPDATE articles SET clustered_at = now() WHERE id = ANY($1::uuid[]) AND clustered_at IS NULL", [unseen]);
  }

  await pool.query("UPDATE stories SET is_featured = false WHERE is_featured");
  await pool.query(
    `UPDATE stories SET is_featured = true WHERE id = (
       SELECT s.id FROM stories s JOIN articles a ON a.story_id = s.id
        WHERE a.published_at > now() - interval '6 hours'
        GROUP BY s.id ORDER BY count(*) DESC LIMIT 1)`
  );

  // Notify about the freshly created stories (at most once per hour).
  if (newStoryIds.length > 0) {
    const { rows: [last] } = await pool.query("SELECT sent_at FROM notifications ORDER BY sent_at DESC LIMIT 1");
    if (!last || Date.now() - new Date(last.sent_at).getTime() > 60 * 60 * 1000) {
      const { rows: [top] } = await pool.query(
        `SELECT s.id, s.title, count(a.id)::int AS n FROM stories s
           LEFT JOIN articles a ON a.story_id = s.id
          WHERE s.id = ANY($1::uuid[]) GROUP BY s.id, s.title
          ORDER BY n DESC, s.created_at DESC LIMIT 1`,
        [newStoryIds]
      );
      if (top) {
        // Say what the story's angle is, not just how many outlets covered it.
        const { rows: leans } = await pool.query(
          `SELECT src.political_lean AS lean FROM articles a JOIN sources src ON src.id = a.source_id
            WHERE a.story_id = $1::uuid AND src.political_lean IS NOT NULL`,
          [top.id]
        );
        const body = `${coverageVerdict(leans.map((r) => r.lean))} · ${top.n} ${top.n === 1 ? "source" : "sources"}`;
        await pool.query(
          "INSERT INTO notifications (title, body, story_count, story_id) VALUES ($1, $2, $3, $4)",
          [top.title, body, newStoryIds.length, top.id]
        );
      }
    }
  }

  return {
    articles_processed: articles.length,
    valid_clusters: validClusters.length,
    articles_assigned: assignments.length,
    singletons: singletonIds.length - attached.size,
    attached_to_existing: attached.size,
    merged_into_existing: mergedIntoExisting,
    detached_outliers: detached.length,
  };
}

/**
 * A story that lost a large part of its articles (a third or more) is named again after its most typical remaining
 * article, and its brief (reworded title and description) is cleared so the next run writes one that matches.
 */
async function renameReshapedStories(byStory: Map<string, any[]>, detached: Set<string>, vectorOf: (id: string) => Vec) {
  for (const [storyId, list] of byStory) {
    const kept = list.filter((a) => !detached.has(a.id));
    if (kept.length === list.length || kept.length === 0 || (list.length - kept.length) / list.length < 1 / 3) continue;
    const lead = kept.find((a) => a.id === medoid(kept.map((k) => k.id), vectorOf))!;
    await pool.query(
      "UPDATE stories SET title = $2, brief_v = NULL, brief_title = NULL, dek = NULL WHERE id = $1",
      [storyId, lead.title.slice(0, 120)]
    );
  }
}

/**
 * Deep cleanup of older stories (the regular run only rechecks the last two days): every story that moved in the
 * last `days` days is checked with the same rule, and the articles that do not belong leave it. They stay without a
 * story if they are too old to be grouped again. Runs weekly, and on demand.
 */
async function cleanupStories(days: number): Promise<{ stories_checked: number; stories_fixed: number; articles_detached: number }> {
  const { rows } = await pool.query(
    `SELECT a.id, a.title, a.summary, a.published_at, a.source_id, a.story_id
       FROM articles a JOIN stories s ON s.id = a.story_id
      WHERE s.last_updated_at >= now() - make_interval(days => $1)`,
    [days]
  );
  const docs: ClusterDoc[] = rows.map((a) => ({
    id: a.id, title: a.title, summary: a.summary, publishedAt: new Date(a.published_at).getTime(), sourceId: a.source_id,
  }));
  const vectorizer = new Vectorizer(docs);
  const vectors = new Map(docs.map((d) => [d.id, vectorizer.vector(d)]));
  const docById = new Map(docs.map((d) => [d.id, d]));
  const byStory = new Map<string, ClusterDoc[]>();
  for (const a of rows) {
    const list = byStory.get(a.story_id) ?? [];
    list.push(docById.get(a.id)!);
    byStory.set(a.story_id, list);
  }
  const detached: string[] = [];
  const fixed: string[] = [];
  for (const [storyId, list] of byStory) {
    const stray = strayArticles(list, vectorizer, (id) => vectors.get(id)!);
    if (stray.length === 0 || stray.length >= list.length) continue;
    detached.push(...stray);
    fixed.push(storyId);
  }
  for (const batch of batchArray(detached, 500)) {
    await pool.query(
      "UPDATE articles SET story_id = NULL, is_primary = false, clustered_at = now() WHERE id = ANY($1::uuid[])",
      [batch]
    );
  }
  const rowsByStory = new Map<string, any[]>();
  for (const a of rows) rowsByStory.set(a.story_id, [...(rowsByStory.get(a.story_id) ?? []), a]);
  await renameReshapedStories(rowsByStory, new Set(detached), (id) => vectors.get(id)!);
  if (fixed.length > 0) {
    // Each outlet keeps one primary article per story, and a story's date follows its newest remaining article.
    await pool.query(
      `UPDATE articles a SET is_primary = true
         FROM (SELECT DISTINCT ON (story_id, source_id) id FROM articles
                WHERE story_id = ANY($1::uuid[])
                ORDER BY story_id, source_id, is_primary DESC, published_at ASC) p
        WHERE a.id = p.id AND NOT a.is_primary`,
      [fixed]
    );
    await pool.query(
      `UPDATE stories s SET last_updated_at = m.latest
         FROM (SELECT story_id, max(published_at) AS latest FROM articles
                WHERE story_id = ANY($1::uuid[]) GROUP BY story_id) m
        WHERE s.id = m.story_id`,
      [fixed]
    );
  }
  return { stories_checked: byStory.size, stories_fixed: fixed.length, articles_detached: detached.length };
}

/** Same reading as the app's coverage tag: the side clearly ahead, or "tous les bords". */
function coverageVerdict(leans: number[]): string {
  if (leans.length < 3) return "Peu de sources";
  const bucket = (l: number) => (l === 1 ? 0 : l <= 3 ? 1 : l === 4 ? 2 : l <= 6 ? 3 : 4);
  const counts = [0, 0, 0, 0, 0];
  for (const l of leans) counts[bucket(l)]++;
  const ranked = counts.map((c, i) => [c, i]).sort((x, y) => y[0] - x[0]);
  if ((ranked[0][0] - ranked[1][0]) / leans.length < 0.1) return "Relayé par tous les bords";
  return ["Surtout relayé à l'extrême gauche", "Surtout relayé à gauche", "Surtout relayé au centre",
          "Surtout relayé à droite", "Surtout relayé à l'extrême droite"][ranked[0][1]];
}

// ── Main Handler ──────────────────────────────────────────────────────────────

async function handle(req: Request): Promise<Response> {
  const secret = process.env.CRON_SECRET;
  if (!secret || req.headers.get("authorization") !== `Bearer ${secret}`) {
    return new Response("Unauthorized", { status: 401 });
  }
  const cleanupDays = Number(new URL(req.url).searchParams.get("cleanup"));
  if (cleanupDays > 0) {
    try {
      const result = await cleanupStories(Math.min(cleanupDays, 90));
      console.log("story cleanup:", JSON.stringify(result));
      return new Response(JSON.stringify({ ok: true, cleanup: result }), { status: 200, headers: { "Content-Type": "application/json" } });
    } catch (err) {
      console.error("story cleanup failed:", err);
      return new Response(JSON.stringify({ ok: false, error: String(err) }), { status: 500, headers: { "Content-Type": "application/json" } });
    }
  }
  const cpuStart = process.cpuUsage();
  const wallStart = Date.now();
  // What Vercel bills as Fluid Active CPU is this CPU time, not the wall time spent waiting on feeds, the database
  // and the language model: one line per run so the cost can be followed in the logs.
  const logCost = (step: string) => {
    const cpu = process.cpuUsage(cpuStart);
    console.log(`refresh-cost ${step}: cpu=${Math.round((cpu.user + cpu.system) / 1000)}ms wall=${Date.now() - wallStart}ms`);
  };

  try {
    // Phase 1: Ingest RSS feeds
    const ingestResult = await ingestRSS();
    logCost("ingest");

    // Phase 2: Cluster unclustered articles into stories
    const clusterResult = await clusterStories();
    logCost("cluster");

    // Phase 3: briefs (reworded title and description, reliable topic) for every feed story,
    // so no story opens on an empty or loading summary.
    let briefsWritten = 0;
    try { briefsWritten = await writeBriefs(); } catch (e) { console.error("briefs failed:", e); }

    // Phase 3b: the Brief. Once a slot opens (matin from 06:00, soir from 18:00, Paris time) its edition is built
    // from the briefs just written; a slot already built is left alone.
    let edition: Record<string, unknown> = {};
    try { edition = await buildEditionIfDue(); } catch (e) { console.error("edition failed:", e); edition = { error: String(e) }; }

    // Phase 4: push the newest alert to registered devices (once briefs exist, so the push carries the
    // reworded title and the description). Respects quiet hours and a minimum gap.
    let push: Record<string, unknown> = {};
    try { push = await sendPendingPush(); } catch (e) { console.error("push failed:", e); push = { error: String(e) }; }

    logCost("done");
    return new Response(
      JSON.stringify({
        ok: true,
        push,
        ingest: {
          new_articles: ingestResult.new_articles,
          source_log: ingestResult.log,
        },
        cluster: clusterResult,
        briefs_written: briefsWritten,
        edition,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.error("refresh-stories error:", message);
    return new Response(
      JSON.stringify({ ok: false, error: message }),
      { status: 500, headers: { "Content-Type": "application/json" } }
    );
  }
}

export const GET = handle;
export const POST = handle;
