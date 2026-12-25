// The pictures of an event's gift card, as the app draws them
// (EventPicturePainter in lib/widgets/event_picture.dart): flat shapes in
// the app's colours on a 100 by 100 grid, with a soft disc behind each.
// Each picture is a list of SVG shapes, [tag, attributes], that the popup
// builds (popup.js). Nothing is downloaded and no file ships with them.

// The app's colours (lib/core/design_system.dart).
const GOLD = '#f0be67';
const EMBER = '#f26b4a';
const AMBER_LIGHT = '#ff9478';
const GREEN = '#6cd5b3';
const GREEN_BRIGHT = '#9ae6cc';
const GREEN_DEEP = '#2e9c7c';
const SKY = '#95c4e7';
const SNOW = '#edf0f3';
const STEEL_LIGHT = '#cdd1d6';
const STEEL_MID = '#8a9197';
const DISC = '#232930';

const round = (n) => Math.round(n * 100) / 100;

const fill = (color) => ({ fill: color });
const line = (color, width) => ({ fill: 'none', stroke: color, 'stroke-width': width, 'stroke-linecap': 'round' });
const circle = (cx, cy, r, paint) => ['circle', { cx: round(cx), cy: round(cy), r, ...paint }];
const ellipse = (l, t, r, b, paint) => ['ellipse', { cx: (l + r) / 2, cy: (t + b) / 2, rx: (r - l) / 2, ry: (b - t) / 2, ...paint }];
const rect = (l, t, r, b, radius, paint) => ['rect', { x: l, y: t, width: r - l, height: b - t, ...(radius && { rx: radius }), ...paint }];
const segment = (x1, y1, x2, y2, paint) => ['line', { x1: round(x1), y1: round(y1), x2: round(x2), y2: round(y2), ...paint }];
const path = (d, paint) => ['path', { d, ...paint }];

function star(cx, cy, r, color) {
  const points = [];
  for (let i = 0; i < 10; i++) {
    const a = (i * Math.PI) / 5 - Math.PI / 2;
    const reach = i % 2 === 0 ? r : r * 0.45;
    points.push(`${round(cx + reach * Math.cos(a))} ${round(cy + reach * Math.sin(a))}`);
  }
  return path(`M${points.join(' L')} Z`, fill(color));
}

function gift() {
  return [
    rect(24, 46, 76, 80, 4, fill(EMBER)),
    rect(20, 36, 80, 48, 4, fill(AMBER_LIGHT)),
    rect(46, 36, 54, 80, 0, fill(GOLD)),
    // The bow: two loops and a knot.
    ellipse(31, 22, 50, 37, line(GOLD, 5)),
    ellipse(50, 22, 69, 37, line(GOLD, 5)),
    circle(50, 35, 5, fill(GOLD)),
  ];
}

function tree() {
  const tier = (top, bottom, half, color) => path(`M50 ${top} L${50 + half} ${bottom} L${50 - half} ${bottom} Z`, fill(color));
  return [
    rect(45, 72, 55, 84, 0, fill(STEEL_MID)),
    tier(44, 74, 28, GREEN_DEEP),
    tier(30, 58, 22, GREEN),
    tier(18, 42, 15, GREEN_BRIGHT),
    ...[[40, 64], [60, 52], [46, 40]].map(([x, y]) => circle(x, y, 3.2, fill(EMBER))),
    star(50, 16, 8, GOLD),
  ];
}

function snow() {
  const shapes = [];
  for (let i = 0; i < 6; i++) {
    const a = (i * Math.PI) / 3 - Math.PI / 2;
    shapes.push(segment(50, 50, 50 + 32 * Math.cos(a), 50 + 32 * Math.sin(a), line(SNOW, 4)));
    const mx = 50 + 20 * Math.cos(a);
    const my = 50 + 20 * Math.sin(a);
    for (const turn of [-0.7, 0.7]) {
      const b = a + turn;
      shapes.push(segment(mx, my, mx + 10 * Math.cos(b), my + 10 * Math.sin(b), line(SKY, 3.5)));
    }
  }
  shapes.push(circle(50, 50, 5, fill(SKY)));
  return shapes;
}

function fireworks() {
  const shapes = [];
  const burst = (cx, cy, r, color, rays) => {
    for (let i = 0; i < rays; i++) {
      const a = (i * 2 * Math.PI) / rays;
      shapes.push(segment(cx + r * 0.35 * Math.cos(a), cy + r * 0.35 * Math.sin(a), cx + r * Math.cos(a), cy + r * Math.sin(a), line(color, 3.5)));
      shapes.push(circle(cx + (r + 4) * Math.cos(a), cy + (r + 4) * Math.sin(a), 2, fill(color)));
    }
  };
  burst(42, 42, 20, GOLD, 10);
  burst(68, 60, 13, EMBER, 8);
  burst(30, 70, 9, SKY, 7);
  return shapes;
}

function flowers() {
  const shapes = [
    segment(50, 56, 50, 86, line(GREEN, 4)),
    path('M50 76 Q64 64 70 72 Q62 82 50 76 Z', fill(GREEN_DEEP)),
  ];
  for (let i = 0; i < 5; i++) {
    const a = (i * 2 * Math.PI) / 5 - Math.PI / 2;
    shapes.push(circle(50 + 14 * Math.cos(a), 40 + 14 * Math.sin(a), 10, fill(EMBER)));
  }
  shapes.push(circle(50, 40, 8, fill(GOLD)));
  return shapes;
}

function lantern() {
  return [
    segment(50, 6, 50, 22, line(STEEL_LIGHT, 2.5)),
    // The glow, then the body and its two caps.
    circle(50, 52, 30, { fill: GOLD, 'fill-opacity': 0.18 }),
    ellipse(28, 26, 72, 78, fill(EMBER)),
    ellipse(40, 26, 60, 78, line(AMBER_LIGHT, 2.5)),
    segment(50, 26, 50, 78, line(AMBER_LIGHT, 2.5)),
    rect(38, 20, 62, 28, 3, fill(GOLD)),
    rect(38, 76, 62, 84, 3, fill(GOLD)),
    segment(50, 84, 50, 94, line(GOLD, 3)),
  ];
}

const DRAWN = { gift, tree, snow, fireworks, flowers, lantern };

// giftArt is the shapes of a picture by its name, the disc behind it
// first. A name this version does not know is drawn as the gift, as in the
// app.
export function giftArt(name) {
  const draw = Object.hasOwn(DRAWN, name) ? DRAWN[name] : gift;
  return [circle(50, 50, 48, fill(DISC)), ...draw()];
}
