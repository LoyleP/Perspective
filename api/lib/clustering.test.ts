// Run with: node --experimental-strip-types --test lib/clustering.test.ts
import { test } from "node:test";
import assert from "node:assert/strict";
import { clusterDocs, entities, nameVocabulary, rubric, strayArticles, tokens, Vectorizer, type ClusterDoc } from "./clustering.ts";

const now = Date.parse("2026-11-18T10:00:00Z");
let n = 0;
const doc = (title: string, source: string, hoursAgo = 1, summary: string | null = null): ClusterDoc => ({
  id: `d${n++}`, title, summary, publishedAt: now - hoursAgo * 3600_000, sourceId: source,
});
const together = (clusters: string[][], a: ClusterDoc, b: ClusterDoc) => clusters.some((c) => c.includes(a.id) && c.includes(b.id));

// Filler from other subjects, so word rarities look like a real batch.
const filler = Array.from({ length: 40 }, (_, i) =>
  doc(`Sujet divers numéro ${i} sur la météo, le sport et la culture ${i * 7}`, `f${i % 9}`, 2));

test("tokens split French elisions and fold plurals", () => {
  assert.deepEqual(tokens("L'Assemblée vote les élections"), ["assemble", "vote", "election"]);
});

test("names are whole phrases plus the surname; a headline's first word needs to be known as a name", () => {
  assert.deepEqual(entities("Nvidia : l’affaire Jensen Huang révèle les failles"), ["jensen huang", "huang"]);
  const known = nameVocabulary(["In Manila, Trump praises Marcos"]);
  assert.ok(entities("Trump tells Imelda Marcos we love you", known).includes("trump"));
  assert.ok(!entities("Comment la ville se prépare").includes("comment"));
});

test("a recurring section label is recognised", () => {
  assert.equal(rubric("Guerre en Ukraine : la Russie abat 1 441 drones")?.label, "guerre en ukraine");
});

test("the same event from several outlets is one story", () => {
  const a = doc("Jensen Huang, ex-patron de Nvidia, entendu au Congrès sur sa liaison", "s1");
  const b = doc("Scandale Nvidia : Jensen Huang convoqué devant le Congrès américain", "s2");
  const c = doc("Nvidia : le Congrès va entendre Jensen Huang après sa démission", "s3");
  const { clusters } = clusterDocs([a, b, c, ...filler]);
  assert.ok(together(clusters, a, b) && together(clusters, a, c));
});

test("two subjects linked only by a chain of weak links stay apart", () => {
  const pensions1 = doc("Marine Le Pen présente sa réforme des retraites par capitalisation", "s1");
  const pensions2 = doc("Réforme des retraites : Marine Le Pen veut un départ à 62 ans et la capitalisation", "s2");
  const bridge = doc("Présidentielle 2027 : Marine Le Pen et Donald Trump, une admiration assumée", "s3");
  const summit1 = doc("Donald Trump arrive en Chine pour un sommet avec Xi Jinping", "s4");
  const summit2 = doc("Sommet en Chine : Donald Trump accueilli par Xi Jinping à Shenzhen", "s5");
  const { clusters } = clusterDocs([pensions1, pensions2, bridge, summit1, summit2, ...filler]);
  assert.ok(together(clusters, pensions1, pensions2));
  assert.ok(together(clusters, summit1, summit2));
  assert.ok(!together(clusters, pensions1, summit1));
});

test("articles of one outlet never make a story on their own", () => {
  const a = doc("Le gouvernement annonce un plan pour l'hôpital public", "s1");
  const b = doc("Hôpital public : le plan du gouvernement détaillé", "s1");
  const { clusters } = clusterDocs([a, b, ...filler]);
  assert.ok(!together(clusters, a, b));
});

test("a single shared town name is not enough", () => {
  const a = doc("Le nouveau phénomène européen des drones Tekever s’installe à Cahors", "s1");
  const b = doc("Trafic d’oiseaux protégés : à Cahors, un parc animalier au cœur d’une enquête", "s2");
  const { clusters } = clusterDocs([a, b, ...filler]);
  assert.ok(!together(clusters, a, b));
});

test("articles published days apart are not linked directly", () => {
  const a = doc("Incendie dans une usine chimique près de Rouen", "s1", 1);
  const b = doc("Incendie dans une usine chimique près de Rouen", "s2", 80);
  const { clusters } = clusterDocs([a, b, ...filler]);
  assert.ok(!together(clusters, a, b));
});

test("a story mixing two subjects keeps the main one and lets the other go", () => {
  const bond = [
    doc("Robert Pattinson choisi comme nouveau James Bond", "s1"),
    doc("James Bond : Robert Pattinson sera le prochain 007", "s2"),
    doc("Jeff Bezos explique le choix de Robert Pattinson pour James Bond", "s3"),
    doc("Robert Pattinson en James Bond : les réactions des fans du 007", "s4"),
  ];
  const comedy = [
    doc("Camembert : la comédie avec Kristin Scott Thomas inspirée du Trivial Pursuit", "s5"),
    doc("Pourquoi voir Camembert, la comédie avec Kristin Scott Thomas", "s6"),
  ];
  const story = [...bond, ...comedy];
  const vectorizer = new Vectorizer([...story, ...filler]);
  const vectors = new Map(story.map((d) => [d.id, vectorizer.vector(d)]));
  const stray = strayArticles(story, vectorizer, (id) => vectors.get(id)!);
  assert.deepEqual(new Set(stray), new Set(comedy.map((d) => d.id)));
});
