// Timings the bench harness reads from window.__roxyPerf. Cheap enough to
// leave on in production builds.
const marks: Record<string, number> = {};
const counters: Record<string, number> = {};
export function mark(name: string) {
  if (!(name in marks)) marks[name] = performance.now();
}
export function count(name: string, by = 1) {
  counters[name] = (counters[name] ?? 0) + by;
}
(window as any).__roxyPerf = { marks, counters };
