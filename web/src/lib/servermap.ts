/*
 * The server map on the Servers page, drawn at build time: the world's land
 * (Natural Earth, from world-atlas) as one SVG path, a marker for each place
 * with servers, and lines from each place to the core hub's (the first hub).
 * A server's place is SERVER_<ID>_COORDS ("lat,lon"), else its location looked
 * up in src/data/places.json; one in neither is listed under the map, not drawn.
 */
import { geoNaturalEarth1, geoPath, type GeoPermissibleObjects } from "d3-geo";
import { feature } from "topojson-client";
import type { Topology } from "topojson-specification";
import land110 from "world-atlas/land-110m.json";
import places from "../data/places.json";
import { net } from "./network";

export interface MapServer { name: string; role: "Hub" | "Leaf" | "Services"; leaf: boolean }
export interface Place { id: string; city: string; country: string; x: number; y: number; lat: number; lon: number; servers: MapServer[]; label: { x: number; y: number; anchor: "start" | "end" | "middle" } }

const W = 960;
const table = places as unknown as Record<string, [number, number, string]>;

function where(location: string, coords = ""): { lat: number; lon: number; country: string } | null {
  const m = coords.match(/^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$/);
  const t = table[Object.keys(table).find((k) => k.toLowerCase() === location.trim().toLowerCase()) ?? ""];
  if (m) return { lat: +m[1], lon: +m[2], country: t?.[2] ?? "" };
  return t ? { lat: t[0], lon: t[1], country: t[2] } : null;
}

export function serverMap() {
  const projection = geoNaturalEarth1().fitWidth(W, { type: "Sphere" } as GeoPermissibleObjects).precision(0.2);
  const path = geoPath(projection);
  // the world without Antarctica and the far north: the frame runs from 58°S to 84°N
  const top = projection([0, 84])![1], bottom = projection([0, -58])![1];
  const topo = land110 as unknown as Topology;
  const land = path(feature(topo, topo.objects.land) as unknown as GeoPermissibleObjects) ?? "";

  const all: { name: string; location: string; coords: string; role: MapServer["role"] }[] = [
    ...net.hubs.map((s) => ({ name: s.name, location: s.location, coords: s.coords, role: "Hub" as const })),
    ...net.leaves.map((s) => ({ name: s.name, location: s.location, coords: s.coords, role: "Leaf" as const })),
    ...(net.servicesLocation ? [{ name: net.services, location: net.servicesLocation, coords: "", role: "Services" as const }] : []),
    ...(net.services2Location ? [{ name: net.services2, location: net.services2Location, coords: "", role: "Services" as const }] : []),
  ];
  const byPlace = new Map<string, Place>();
  const unplaced: { name: string; location: string; role: string }[] = [];
  for (const s of all) {
    const w = where(s.location, s.coords);
    if (!w) { unplaced.push(s); continue; }
    const key = `${w.lat.toFixed(2)},${w.lon.toFixed(2)}`;
    if (!byPlace.has(key)) {
      const [x, y] = projection([w.lon, w.lat])!;
      byPlace.set(key, { id: `place-${s.location.toLowerCase().replace(/[^a-z0-9]+/g, "-")}`, city: s.location, country: w.country, x, y, lat: w.lat, lon: w.lon, servers: [], label: { x: x + 12, y: y + 5, anchor: "start" } });
    }
    byPlace.get(key)!.servers.push({ name: s.name, role: s.role, leaf: s.role === "Leaf" });
  }
  const list = [...byPlace.values()];
  // labels: right of the marker, else left, else above or below, where no other marker or label is
  const textW = (t: string) => t.length * 8.6;
  const boxes: { x0: number; x1: number; y0: number; y1: number }[] = list.map((p) => ({ x0: p.x - 8, x1: p.x + 8, y0: p.y - 8, y1: p.y + 8 }));
  const free = (b: { x0: number; x1: number; y0: number; y1: number }) => b.x0 >= 0 && b.x1 <= W && !boxes.some((o) => b.x0 < o.x1 && b.x1 > o.x0 && b.y0 < o.y1 && b.y1 > o.y0);
  for (const p of list) {
    const w = textW(p.city);
    const tries: Place["label"][] = [
      { x: p.x + 12, y: p.y + 5, anchor: "start" },
      { x: p.x - 12, y: p.y + 5, anchor: "end" },
      { x: p.x, y: p.y - 14, anchor: "middle" },
      { x: p.x, y: p.y + 24, anchor: "middle" },
    ];
    const box = (l: Place["label"]) => {
      const x0 = l.anchor === "start" ? l.x : l.anchor === "end" ? l.x - w : l.x - w / 2;
      return { x0, x1: x0 + w, y0: l.y - 13, y1: l.y + 4 };
    };
    p.label = tries.find((l) => free(box(l))) ?? tries[0];
    boxes.push(box(p.label));
  }
  // the core: the place of the first hub that has one
  const core = list.find((p) => p.servers.some((s) => s.role === "Hub")) ?? list[0];
  const links = core ? list.filter((p) => p !== core).map((p) => path({ type: "LineString", coordinates: [[core.lon, core.lat], [p.lon, p.lat]] } as GeoPermissibleObjects) ?? "") : [];
  return { width: W, height: Math.round(bottom - top), top, land, places: list, core, links, unplaced };
}
