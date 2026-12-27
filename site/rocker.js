// 40 real knocks and the Mac they rocked. Each dot is the end that was dipping
// at that knock's hardest moment, and the Mac in the middle dips the same way.
import { REAL } from './knocks.js';

const SVG = 'http://www.w3.org/2000/svg';
const RING = 262;
const GAP = 13.5;

/**
 * Turning by (pitch, roll) dips the end at (roll, -pitch): x to the right, y
 * away from you. On screen y runs down, towards you.
 * @param {number[]} turn
 */
const dips = ([pitch, roll]) => {
  const long = Math.hypot(pitch, roll);
  return { x: roll / long, y: pitch / long };
};

/** @param {string} name @param {Record<string, string | number>} attributes */
function draw(name, attributes) {
  const el = document.createElementNS(SVG, name);
  for (const [key, value] of Object.entries(attributes)) el.setAttribute(key, String(value));
  return el;
}

/** @param {HTMLElement} stage */
export function rocker(stage) {
  const floor = document.createElement('div');
  floor.className = 'floor';
  const ring = draw('svg', { viewBox: '-460 -460 920 920' });
  // A quarter of the ring each: the two ends of a line share a colour.
  const quarter = (/** @type {number} */ x, /** @type {number} */ y) => `M0 0H${x * RING}A${RING} ${RING} 0 0 ${x * y > 0 ? 1 : 0} 0 ${y * RING}Z`;
  ring.append(
    draw('path', { class: 'l', d: quarter(-1, 1) + quarter(1, -1) }),
    draw('path', { class: 'r', d: quarter(1, 1) + quarter(-1, -1) }),
    draw('circle', { class: 'edge', r: RING }),
  );

  // Knocks that point the same way stack outwards, like a tally.
  const order = [];
  for (const day of [0, 10]) for (let i = 0; i < 10; i++) order.push({ side: 'l', turn: REAL.left[day + i] }, { side: 'r', turn: REAL.right[day + i] });
  /** @type {{ x: number, y: number }[]} */
  const placed = [];
  const knocks = order.map(({ side, turn }) => {
    const to = dips(turn);
    let far = RING + 17;
    const at = () => ({ x: to.x * far, y: to.y * far });
    while (placed.some((p) => Math.hypot(p.x - at().x, p.y - at().y) < GAP)) far += 1;
    placed.push(at());
    const dot = draw('circle', { class: `${side} knock`, cx: at().x.toFixed(1), cy: at().y.toFixed(1), r: 5.6 });
    ring.append(dot);
    return { dot, to };
  });

  const mac = document.createElement('div');
  mac.className = 'mac';
  for (let i = 0; i < 6; i++) mac.append(document.createElement('i'));
  const top = document.createElement('div');
  top.className = 'top';
  for (let i = 0; i < 5; i++) top.append(document.createElement('b'));
  top.append(document.createElement('s'));
  mac.append(top);
  const shade = document.createElement('div');
  shade.className = 'shade';
  floor.append(ring, shade, mac);
  stage.append(floor);

  // How far it has tipped, as an axis and an angle in one.
  const tip = { x: 0, y: 0, vx: 0, vy: 0 };
  let frame = 0;
  let before = 0;
  const step = (/** @type {number} */ now) => {
    for (let left = Math.min(now - before, 50) / 1000; left > 0; left -= 0.004) {
      const dt = Math.min(left, 0.004);
      tip.vx += (-520 * tip.x - 7.5 * tip.vx) * dt;
      tip.vy += (-520 * tip.y - 7.5 * tip.vy) * dt;
      tip.x += tip.vx * dt;
      tip.y += tip.vy * dt;
    }
    before = now;
    const angle = Math.hypot(tip.x, tip.y);
    const still = angle < 0.02 && Math.hypot(tip.vx, tip.vy) < 0.6;
    mac.style.transform = still ? '' : `translateZ(26px) rotate3d(${(tip.x / angle).toFixed(4)}, ${(tip.y / angle).toFixed(4)}, 0, ${angle.toFixed(3)}deg)`;
    frame = still ? 0 : requestAnimationFrame(step);
  };
  const rock = (/** @type {{ x: number, y: number }} */ to, push = 210) => {
    tip.vx -= to.y * push;
    tip.vy += to.x * push;
    if (frame) return;
    before = performance.now();
    frame = requestAnimationFrame(step);
  };

  const calm = matchMedia('(prefers-reduced-motion: reduce)');
  for (const { dot, to } of knocks) dot.addEventListener('pointerenter', () => calm.matches || rock(to));

  return {
    /** Knock all 40 again, in the order they were knocked. */
    play() {
      if (calm.matches) return stage.classList.add('done');
      knocks.forEach(({ dot, to }, i) => setTimeout(() => {
        dot.classList.add('in');
        rock(to, 150);
        if (i === knocks.length - 1) stage.classList.add('done');
      }, 250 + i * 135));
    },
  };
}
