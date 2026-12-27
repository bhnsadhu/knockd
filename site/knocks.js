// What the page makes of your clicks. The rules and the words are the app's own
// (Sources/KnockCore/PatternGrouper.swift and Sources/KnockdApp/AppModel.swift):
// knocks belong together until it has been quiet for a moment, two to four on
// one side run that side's action, and anything else runs nothing.

/** Quiet that ends a pattern, in ms. The app starts at 600 and then learns your pace. */
export const QUIET = 480;

/**
 * @typedef {{ at: number, side: 'left' | 'right' }} Knock
 * @param {Knock[]} knocks
 * @returns {{ run: 'left' | 'right' | null, say: string }}
 */
export function read(knocks) {
  const count = knocks.length;
  if (count < 2 || count > 4) return { run: null, say: `Heard ${count} knock${count === 1 ? '' : 's'}. Knock twice.` };
  const { side } = knocks[0];
  if (knocks.some((k) => k.side !== side)) return { run: null, say: 'Heard both sides. Keep every knock on one side.' };
  return { run: side, say: '' };
}

/**
 * Were the last five knocks the one everybody knows? Shave, and a hair, cut:
 * long, short, short, long. Returns one beat in ms, or 0.
 * @param {Knock[]} knocks
 */
export function haircut(knocks) {
  if (knocks.length !== 5) return 0;
  const [shave, and, a, hair] = knocks.slice(1).map((k, i) => k.at - knocks[i].at);
  return Math.min(shave, hair) > 1.4 * Math.max(and, a) ? (shave + and + a + hair) / 3 : 0;
}

/**
 * 40 real knocks from Tests/KnockCoreTests/RealKnockTests.swift: pitch and roll
 * at each knock's hardest moment, in the order they were knocked.
 */
export const REAL = {
  left: [
    [0.875, -0.477], [0.865, -0.487], [-0.967, 0.164], [0.566, -0.814], [0.663, -0.743], [0.833, -0.54], [-0.886, 0.438], [0.893, -0.435], [0.924, -0.381], [-0.903, 0.408],
    [-0.999, -0.022], [-0.971, 0.237], [-0.908, 0.418], [-0.954, 0.295], [-0.985, 0.166], [-0.965, 0.261], [-0.945, 0.326], [-0.934, 0.358], [-0.99, 0.128], [-0.979, 0.204],
  ],
  right: [
    [0.812, 0.572], [0.83, 0.544], [0.874, 0.48], [0.824, 0.553], [0.85, 0.525], [-0.987, -0.15], [0.89, 0.456], [0.864, 0.504], [0.93, -0.367], [0.983, -0.174],
    [-0.996, -0.088], [-0.767, -0.642], [-1, -0.001], [-1, 0.025], [-0.887, -0.461], [-0.993, -0.115], [-0.929, -0.369], [-0.761, -0.648], [0.948, 0.319], [-0.896, -0.445],
  ],
};
