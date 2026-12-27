// The aluminium: a MacBook's palm rest that ripples where you knock.
//
// The ripples are what a knock does to a real metal plate. Bending waves travel
// faster the shorter they are, so the tight ripples lead and the slow ones
// follow. For one tap at one point that has an exact answer, sin(r² / 4bt), so
// nothing is simulated from frame to frame, and nothing is drawn while the
// metal is still.

const MOST = 8;
/** A ripple has died away after this many seconds. */
export const RINGS = 2.6;

const VERTEX = `#version 300 es
in vec2 corner;
void main() { gl_Position = vec4(corner, 0., 1.); }`;

const FRAGMENT = `#version 300 es
precision highp float;
uniform vec2 size;            // of the deck, in CSS pixels
uniform float dense;          // screen pixels in a CSS pixel
uniform float now;
uniform vec4 knocks[${MOST}]; // where, when, and which side: -1 left, 1 right, 0 the page's own
uniform float black;          // 0 silver, 1 space black
uniform vec4 pad;             // the trackpad's middle and half its size
uniform float padRound;
uniform float deckRound;
uniform vec4 lip;             // where a thumb opens the lid: middle and half its size
uniform sampler2D words;
uniform vec4 wordsAt;
uniform vec4 struck[2];       // each word: where and when it was struck in
uniform vec3 left;
uniform vec3 right;
out vec4 pixel;

const float STIFF = 2700.;    // how fast ripples run, px² a second
const float TIGHT = 0.2;      // the tightest ripple a knuckle makes, radians a pixel

float box(vec2 p, vec2 half_, float r) {
  vec2 q = abs(p) - half_ + r;
  return min(max(q.x, q.y), 0.) + length(max(q, 0.)) - r;
}
float grain(vec2 p) {
  uvec2 q = uvec2(ivec2(p)) * uvec2(1597334677u, 3812015801u);
  uint n = (q.x ^ q.y) * 1597334677u;
  return float((n ^ (n >> 15u)) & 0xffffffu) / 16777215.;
}
vec2 word(vec2 p) {
  vec2 at = (p - wordsAt.xy) / wordsAt.zw;
  if (min(at.x, at.y) < 0. || max(at.x, at.y) > 1.) return vec2(0.);
  return texture(words, at).rg;
}

void main() {
  vec2 p = vec2(gl_FragCoord.x, size.y * dense - gl_FragCoord.y) / dense;

  // How far the surface leans here, and whose knock it was.
  vec2 lean = vec2(0.);
  vec3 lit = vec3(0.);
  for (int i = 0; i < ${MOST}; i++) {
    float t = now - knocks[i].z;
    if (knocks[i].z <= 0. || t <= 0. || t > ${RINGS.toFixed(1)}) continue;
    vec2 d = p - knocks[i].xy;
    float r = length(d) + .001;
    float k = r / (2. * STIFF * t);
    float reach = exp(-1.4 * pow(k / TIGHT, 3.)) * exp(-t / .55) / (1. + r / 210.);
    float wave = sin(r * k * .5) * reach;
    lean += wave * d / r;
    vec3 whose = knocks[i].w < 0. ? left : knocks[i].w > 0. ? right : vec3(.75);
    lit += whose * reach * smoothstep(-.2, 1., sin(r * k * .5));
    // The dent itself, for a moment.
    lit += whose * exp(-r * r / 500.) * exp(-t / .09) * 1.6;
  }

  // The trackpad is its own piece, so less of a ripple reaches it.
  float inPad = box(p - pad.xy, pad.zw, padRound);
  float onPad = smoothstep(.7, -.7, inPad);
  lean *= mix(1., .5, onPad);
  lit *= mix(1., .4, onPad);

  // Blasted metal under one long light above the screen.
  vec2 at = p / size;
  float shade = mix(1., .9, smoothstep(0., 1., at.y));
  shade += .05 * exp(-pow((at.x - .32) / .34, 2.) - pow((at.y - .3) / .5, 2.));
  shade -= .04 * exp(-pow((at.x - .95) / .3, 2.));
  vec3 metal = mix(vec3(.862, .866, .878), vec3(.158, .158, .166), black) * shade;
  float light = dot(lean, vec2(.42, -.9));
  metal *= 1. + light * mix(.36, 1.15, black);
  metal += max(light, 0.) * max(light, 0.) * mix(.25, .34, black);

  // Every grain faces its own way, so some catch the light as a ripple passes.
  float g = grain(floor(gl_FragCoord.xy));
  metal += (g - .5) * mix(.022, .02, black);
  metal += smoothstep(.985, 1., g) * min(length(lean) * 1.6, 1.) * mix(.1, .3, black);
  // Light adds its colour to dark metal, and takes the others away from bright metal.
  metal += lit * mix(.06, .34, black);
  metal -= (max(max(lit.r, lit.g), lit.b) - lit) * .5 * (1. - black);

  // The trackpad: a hair lighter, with a gap around it.
  metal += onPad * mix(.012, .018, black);
  float gap = smoothstep(1.5, .3, abs(inPad));
  metal = mix(metal, metal * mix(.6, .3, black), gap);
  float under = smoothstep(1.6, .2, abs(inPad - 1.7)) * smoothstep(pad.w - padRound - 30., pad.w, p.y - pad.y);
  metal += under * mix(.12, .07, black);

  // The words are polished into it. A mirror shows a ripple far more than blasted metal does.
  vec2 bent = p + lean * 9.;
  vec2 cut = word(bent);
  vec2 above = word(bent - vec2(0., 1.2));
  vec2 below = word(bent + vec2(0., 1.2));
  float shown = 0., high = 0., low = 0.;
  for (int i = 0; i < 2; i++) {
    float t = now - struck[i].z;
    float in_ = struck[i].z <= 0. ? 0. : smoothstep(0., 60., 1500. * t - length(p - struck[i].xy));
    shown += cut[i] * in_;
    high += above[i] * in_;
    low += below[i] * in_;
  }
  float down = (p.y - wordsAt.y) / wordsAt.w + lean.y * 1.5 + lean.x * .6;
  vec3 mirror = mix(
    mix(vec3(.05, .052, .058), vec3(.23, .235, .25), smoothstep(.95, .1, down)),
    mix(vec3(.74, .745, .765), vec3(1.), smoothstep(.95, .25, down)),
    black);
  mirror += lit * mix(.5, .1, black);
  metal = mix(metal, mirror, clamp(shown, 0., 1.));
  metal += (low - high) * mix(-.1, -.16, black) * (1. - shown);

  // Its front edge, with the scoop your thumb goes in.
  float edge = box(p - vec2(size.x * .5, size.y * .5 - deckRound), vec2(size.x * .5, size.y * .5 + deckRound), deckRound);
  float scoop = box(p - lip.xy, lip.zw, lip.w);
  float inScoop = smoothstep(.7, -.7, scoop);
  float into = smoothstep(lip.y - lip.w, size.y, p.y);
  metal = mix(metal, metal * mix(mix(.62, .4, black), mix(1.06, 1.5, black), into), inScoop);
  metal *= 1. - .16 * smoothstep(-14., 0., edge);
  float cutEdge = smoothstep(1.4, .2, abs(edge + 2.2));
  metal += cutEdge * mix(.13, .2, black) * (.55 + .45 * sin(at.x * 5. + 1.)) * smoothstep(.3, 1., at.y) * (1. - inScoop);

  float there = smoothstep(.6, -.6, edge);
  pixel = vec4(clamp(metal, 0., 1.) * there, there);
}`;

/** @param {string} hex */
const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);

/**
 * @param {HTMLCanvasElement} canvas
 * @param {{ left: string, right: string }} colours
 */
export function metal(canvas, colours) {
  const gl = canvas.getContext('webgl2', { antialias: false, alpha: true, premultipliedAlpha: true });
  if (!gl) return null;

  const program = gl.createProgram();
  for (const [kind, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]]) {
    const shader = gl.createShader(/** @type {number} */ (kind));
    gl.shaderSource(shader, /** @type {string} */ (source));
    gl.compileShader(shader);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
    console.warn(gl.getProgramInfoLog(program), gl.getAttachedShaders(program).map((s) => gl.getShaderInfoLog(s)).join('\n'));
    return null;
  }
  gl.useProgram(program);
  const at = (/** @type {string} */ name) => gl.getUniformLocation(program, name);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const corner = gl.getAttribLocation(program, 'corner');
  gl.enableVertexAttribArray(corner);
  gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);

  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  for (const [key, value] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, key, value);
  gl.uniform3fv(at('left'), rgb(colours.left));
  gl.uniform3fv(at('right'), rgb(colours.right));

  const heard = new Float32Array(MOST * 4);
  const struck = new Float32Array(8);
  const where = { now: at('now'), knocks: at('knocks'), black: at('black'), struck: at('struck') };
  let next = 0;
  let black = 0;

  return {
    /** @param {{ width: number, height: number, dense: number, pad: number[], padRound: number, deckRound: number, lip: number[], words: HTMLCanvasElement, wordsAt: number[] }} o */
    lay(o) {
      canvas.width = Math.round(o.width * o.dense);
      canvas.height = Math.round(o.height * o.dense);
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.uniform2f(at('size'), canvas.width / o.dense, canvas.height / o.dense);
      gl.uniform1f(at('dense'), o.dense);
      gl.uniform4fv(at('pad'), o.pad);
      gl.uniform1f(at('padRound'), o.padRound);
      gl.uniform1f(at('deckRound'), o.deckRound);
      gl.uniform4fv(at('lip'), o.lip);
      gl.uniform4fv(at('wordsAt'), o.wordsAt);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, o.words);
    },
    /** @param {number} x @param {number} y @param {number} now @param {-1 | 0 | 1} side */
    knock(x, y, now, side) {
      heard.set([x, y, now, side], next * 4);
      next = (next + 1) % MOST;
    },
    /** Strike a word in at a point; -9 means it has always been there. @param {0 | 1} i @param {number} x @param {number} y @param {number} now */
    strike(i, x, y, now) {
      struck.set([x, y, now, 0], i * 4);
    },
    /** @param {boolean} on */
    finish(on) {
      black = on ? 1 : 0;
    },
    /** @param {number} now */
    draw(now) {
      gl.uniform1f(where.now, now);
      gl.uniform1f(where.black, black);
      gl.uniform4fv(where.knocks, heard);
      gl.uniform4fv(where.struck, struck);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    },
  };
}
