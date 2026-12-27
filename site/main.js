// The page is a MacBook. Knock on it and it does what Knockd does.
import { metal, RINGS } from './deck.js';
import { QUIET, haircut, read } from './knocks.js';
import { rocker } from './rocker.js';

/** @typedef {'left' | 'right'} Side */
const $ = (/** @type {string} */ s) => /** @type {HTMLElement} */ (document.querySelector(s));
const root = document.documentElement;
const header = $('header');
const deck = $('.deck');
const canvas = /** @type {HTMLCanvasElement} */ ($('.metal'));
const pad = $('.pad');
const said = $('.said');
const words = /** @type {HTMLElement[]} */ ([...document.querySelectorAll('h1 span')]);
const palms = { left: $('.palm.left'), right: $('.palm.right') };
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const night = matchMedia('(prefers-color-scheme: dark)');
/** Seconds, never near zero. */
const clock = () => performance.now() / 1000 + 100;

// ── The metal ────────────────────────────────────────────────────────────────

const surface = metal(canvas, { left: '#3f93ff', right: '#ff7a33' });
let black = night.matches;

/** Where something is on the deck, however far the deck has tipped. @param {HTMLElement | null} el */
function place(el) {
  const at = { x: 0, y: 0, w: el?.offsetWidth ?? 0, h: el?.offsetHeight ?? 0 };
  for (; el && el !== deck; el = /** @type {HTMLElement | null} */ (el.offsetParent)) {
    at.x += el.offsetLeft;
    at.y += el.offsetTop;
  }
  return at;
}

/** The words, drawn where the page would have put them. @param {number} dense */
function lettering(dense) {
  const at = words.map(place);
  const left = Math.min(...at.map((w) => w.x)) - 12;
  const top = Math.min(...at.map((w) => w.y)) - 12;
  const right = Math.max(...at.map((w) => w.x + w.w)) + 12;
  const bottom = Math.max(...at.map((w) => w.y + w.h)) + 12;
  const sheet = document.createElement('canvas');
  sheet.width = Math.ceil((right - left) * dense);
  sheet.height = Math.ceil((bottom - top) * dense);
  const pen = /** @type {CanvasRenderingContext2D} */ (sheet.getContext('2d'));
  pen.scale(dense, dense);
  pen.globalCompositeOperation = 'lighter';
  words.forEach((word, i) => {
    const css = getComputedStyle(word);
    pen.font = `${css.fontWeight} ${css.fontSize} ${css.fontFamily}`;
    pen.fillStyle = i ? '#0f0' : '#f00';
    const letters = word.textContent ?? '';
    const m = pen.measureText(letters);
    const base = at[i].y - top + (at[i].h - m.fontBoundingBoxAscent - m.fontBoundingBoxDescent) / 2 + m.fontBoundingBoxAscent;
    const spacing = parseFloat(css.letterSpacing) || 0;
    for (let n = 0; n < letters.length; n++) pen.fillText(letters[n], at[i].x - left + pen.measureText(letters.slice(0, n + 1)).width - pen.measureText(letters[n]).width + n * spacing, base);
  });
  return { words: sheet, wordsAt: [left, top, right - left, bottom - top] };
}

function lay() {
  if (!surface) return;
  const dense = Math.min(Math.max(devicePixelRatio || 1, 1.5), 2);
  const { w: width, h: height } = place(deck);
  const round = parseFloat(getComputedStyle(deck).borderBottomLeftRadius);
  const p = place(pad);
  surface.lay({
    width, height, dense,
    pad: [p.x + p.w / 2, p.y + p.h / 2, p.w / 2, p.h / 2],
    padRound: parseFloat(getComputedStyle(pad).borderTopLeftRadius),
    deckRound: round,
    lip: [width / 2, height + 6, width * 0.085, 17],
    ...lettering(dense),
  });
  surface.finish(black);
  surface.draw(clock());
}

// ── Moving ───────────────────────────────────────────────────────────────────

/** How far the deck has tipped, in degrees, and how fast it's tipping. */
const tip = { x: 0, y: 0, vx: 0, vy: 0 };
let until = 0;
let frame = 0;
let before = 0;
let seen = true;

function step() {
  const now = clock();
  let left = Math.min(now - before, 0.05);
  before = now;
  for (; left > 0; left -= 0.004) {
    const dt = Math.min(left, 0.004);
    for (const [at, v] of /** @type {const} */ ([['x', 'vx'], ['y', 'vy']])) {
      tip[v] += (-1500 * tip[at] - 12 * tip[v]) * dt;
      tip[at] += tip[v] * dt;
    }
  }
  const rocking = Math.abs(tip.x) + Math.abs(tip.y) > 0.004 || Math.abs(tip.vx) + Math.abs(tip.vy) > 0.2;
  header.style.setProperty('--tip', rocking ? `perspective(1500px) rotateX(${tip.x.toFixed(4)}deg) rotateY(${tip.y.toFixed(4)}deg)` : 'none');
  if (seen) surface?.draw(now);
  frame = now < until || rocking ? requestAnimationFrame(step) : 0;
}

function wake() {
  until = clock() + RINGS;
  if (frame) return;
  before = clock();
  frame = requestAnimationFrame(step);
}

/**
 * Hit the deck. A knock tips it toward the corner it lands by, and it rocks back.
 * @param {number} x @param {number} y @param {Side} side @param {boolean} [own] The page's own knock, not yours.
 */
function hit(x, y, side, own = false) {
  if (calm.matches) return;
  surface?.knock(x, y, clock(), own ? 0 : side === 'left' ? -1 : 1);
  const push = own ? 26 : 46;
  tip.vx -= push;
  tip.vy += side === 'left' ? -push : push;
  if (!own && navigator.userActivation?.hasBeenActive) navigator.vibrate?.(9);
  wake();
}

// ── Knocking ─────────────────────────────────────────────────────────────────

/** @type {import('./knocks.js').Knock[]} */
let heard = [];
let quiet = 0;
let hush = 0;
const hint = said.innerHTML;

/** @param {string} text */
function tell(text) {
  said.textContent = text;
  clearTimeout(hush);
  hush = setTimeout(() => (said.innerHTML = hint), 6000);
}

function count() {
  for (const side of /** @type {const} */ (['left', 'right'])) {
    const dots = /** @type {HTMLElement} */ (palms[side].querySelector('.dots'));
    const n = heard.filter((k) => k.side === side).length;
    while (dots.children.length < Math.max(2, n)) dots.append(document.createElement('i'));
    while (dots.children.length > Math.max(2, n)) dots.lastChild?.remove();
    [...dots.children].forEach((dot, i) => dot.classList.toggle('on', i < n));
  }
}

/** @param {Side} side @param {number} x @param {number} y */
function knock(side, x, y) {
  hit(x, y, side);
  heard.push({ at: performance.now(), side });
  wait(x, y);
}

/** @param {number} x @param {number} y */
function wait(x, y) {
  count();
  clearTimeout(quiet);
  const beat = haircut(heard);
  quiet = setTimeout(beat ? () => twoBits(beat) : () => settle(x, y), beat ? beat * 2 : QUIET);
}

/** @param {number} x @param {number} y */
function settle(x, y) {
  const { run, say } = read(heard);
  heard = [];
  setTimeout(() => heard.length || count(), 700);
  if (!run) return tell(say);
  tell(`Knock ${run} → ${run === 'left' ? 'Dark Mode' : 'Screenshot'}`);
  if (run === 'left') darkMode(x, y);
  else screenshot();
}

/** Shave and a haircut. @param {number} beat */
function twoBits(beat) {
  heard = [];
  tell('Two bits.');
  const { w, h } = place(deck);
  hit(w * 0.14, h * 0.7, 'left', true);
  setTimeout(() => hit(w * 0.86, h * 0.7, 'right', true), beat);
  setTimeout(() => heard.length || count(), 700);
}

deck.addEventListener('pointerdown', (e) => {
  if (e.button) return;
  const on = /** @type {Element} */ (e.target);
  if (on.closest('.row')) return;
  if (on.closest('.pad')) return tell("That's the trackpad. Knock beside it.");
  const box = deck.getBoundingClientRect();
  const x = e.clientX - box.left;
  knock(x < box.width / 2 ? 'left' : 'right', x, e.clientY - box.top);
});
// That finger was starting to scroll, not knocking.
deck.addEventListener('pointercancel', () => {
  heard.pop();
  count();
  if (!heard.length) clearTimeout(quiet);
});
for (const side of /** @type {const} */ (['left', 'right'])) {
  const palm = palms[side];
  const middle = () => {
    const { x, y, w, h } = place(palm);
    return /** @type {const} */ ([x + w / 2, y + h * 0.4]);
  };
  // A key press or a screen reader. The mouse and touch are heard above, on the way down.
  palm.addEventListener('click', (e) => e.detail === 0 && knock(side, ...middle()));
  addEventListener('keydown', (e) => {
    if (e.key !== (side === 'left' ? 'ArrowLeft' : 'ArrowRight') || e.metaKey || e.ctrlKey || e.altKey || !seen) return;
    e.preventDefault();
    if (!e.repeat) knock(side, ...middle());
  });
}

// ── What the two sides do ────────────────────────────────────────────────────

/** @param {boolean} on */
function wear(on) {
  black = on;
  root.dataset.finish = on ? 'black' : 'silver';
  for (const tint of document.querySelectorAll('meta[name=theme-color]')) tint.setAttribute('content', on ? '#28282a' : '#d3d4d7');
  surface?.finish(on);
  surface?.draw(clock());
}

/** @param {number} x @param {number} y Where on the deck it was knocked. */
function darkMode(x, y) {
  const to = !black;
  if (calm.matches || !document.startViewTransition) return wear(to);
  const box = deck.getBoundingClientRect();
  const from = [x + box.left, y + box.top];
  const far = Math.hypot(Math.max(from[0], innerWidth - from[0]), Math.max(from[1], innerHeight - from[1]));
  document.startViewTransition(() => wear(to)).ready.then(() => {
    const at = `${from[0]}px ${from[1]}px`;
    root.animate({ clipPath: [`circle(0 at ${at})`, `circle(${far}px at ${at})`] }, { duration: 620, easing: 'cubic-bezier(0.3, 0, 0.2, 1)', pseudoElement: '::view-transition-new(root)' });
  }, () => {});
}

function screenshot() {
  const small = document.createElement('canvas');
  const wide = innerWidth < 700 ? 118 : 216;
  const k = wide / innerWidth;
  small.width = wide * 2;
  small.height = innerHeight * k * 2;
  small.style.width = `${wide}px`;
  const pen = /** @type {CanvasRenderingContext2D} */ (small.getContext('2d'));
  pen.scale(2 * k, 2 * k);
  pen.fillStyle = getComputedStyle(document.body).backgroundColor;
  pen.fillRect(0, 0, innerWidth, innerHeight);
  const box = deck.getBoundingClientRect();
  surface?.draw(clock());
  pen.drawImage(canvas, box.left, box.top, box.width, box.height);
  pen.fillStyle = '#0b0b0c';
  for (const key of deck.querySelectorAll('.off i, .key')) {
    const at = key.getBoundingClientRect();
    pen.beginPath();
    pen.roundRect(at.left, at.top, at.width, at.height, 9);
    pen.fill();
  }
  const ink = getComputedStyle(pad);
  pen.fillStyle = ink.color;
  for (const el of /** @type {HTMLElement[]} */ ([...header.querySelectorAll('.lead, .button')])) {
    const at = el.getBoundingClientRect();
    const lines = el.matches('.button') ? [[at.width, at.height]] : [[0.96, 12], [0.9, 12], [0.55, 12]].map(([w, h]) => [w * at.width, h]);
    lines.forEach(([w, h], i) => {
      pen.beginPath();
      pen.roundRect(at.left, at.top + 6 + (i * at.height) / lines.length, w, h, h / 2);
      pen.fill();
    });
  }
  small.addEventListener('animationend', () => small.remove());
  $('.shot').replaceChildren(small);
}

// ── Start ────────────────────────────────────────────────────────────────────

count();
if (surface) {
  deck.classList.add('drawn');
  if (calm.matches || document.hidden) {
    surface.strike(0, 0, 0, 1);
    surface.strike(1, 0, 0, 1);
  } else {
    // Knock, knock: the page's name goes in one hit at a time.
    [450, 800].forEach((wait, i) => setTimeout(() => {
      const { x, y, w, h } = place(words[i]);
      surface.strike(/** @type {0 | 1} */ (i), x + w / 2, y + h / 2, clock());
      hit(x + w / 2, y + h / 2, i ? 'right' : 'left', true);
    }, wait));
  }
  new ResizeObserver(lay).observe(deck);
  canvas.addEventListener('webglcontextlost', () => deck.classList.remove('drawn'));
}
wear(black);
night.addEventListener('change', (e) => wear(e.matches));
new IntersectionObserver(([e]) => (seen = e.isIntersecting)).observe(deck);

const stage = $('.rocker');
const { play } = rocker(stage);
new IntersectionObserver(([e], watch) => {
  if (!e.isIntersecting) return;
  watch.disconnect();
  play();
}, { threshold: 0.45 }).observe(stage);

const copy = $('.copy');
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText($('.command code').textContent ?? '');
    copy.textContent = 'Copied';
  } catch {
    getSelection()?.selectAllChildren($('.command code'));
    copy.textContent = 'Press ⌘C';
  }
  setTimeout(() => (copy.textContent = 'Copy'), 2000);
});
