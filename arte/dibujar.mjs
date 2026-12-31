// Dibuja los stickers y el fondo de las tarjetas que envía el bot. Solo hace falta al cambiar un dibujo:
//   cd arte && npm install && node dibujar.mjs
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { tronco, hojas, curva } from './ilustracion.js';
const destino = (nombre) => fileURLToPath(new URL(`../nodo-telegram/gestos/${nombre}`, import.meta.url));
const LOGO = readFileSync(new URL('logo.svg', import.meta.url), 'utf8');

const TINTA = '#2b1710', CORTEZA = '#b5461f', HONDA = '#7e2f17', LAMINA = '#d9764a', PAPEL = '#fbdcc6';
const TONOS = ['#c9572c', '#d9764a', '#b5461f', '#e08d63'], VERDES = ['#1f5b45', '#2f7355', '#4e9470'];
const HOJA = 'M0 12C-5 5-5-6 0-13C5-6 5 5 0 12ZM-1 11C-10 9-13 1-12-6C-5-4-1 3-1 11ZM1 11C10 9 13 1 12-6C5-4 1 3 1 11Z';
const hoja = (x, y, giro, tamano, tono) => `<path d="${HOJA}" transform="translate(${x} ${y}) rotate(${giro}) scale(${tamano})" fill="${VERDES[tono]}"/>`;

// ---------------------------------------------------------------- La mascota
const CUERPO = 'M150 150C186 112 226 136 256 138C286 136 326 112 362 150C410 200 388 276 370 326C354 374 348 446 314 446C280 446 292 366 256 366C220 366 232 446 198 446C164 446 158 374 142 326C124 276 102 200 150 150Z';
const BUFANDA = 'M129 280C178 306 226 272 280 292C322 307 352 292 384 278C381 300 376 316 371 332C332 346 300 318 250 336C206 352 176 330 143 330C137 312 132 296 129 280Z';
const brazo = (d) => ({ d, brazo: true });
const pinta = ({ brazos, detras = '', cara, delante = '' }) => {
  const b = (color, ancho) => brazos.map(({ d }) => `<path d="${d}" fill="none" stroke="${color}" stroke-width="${ancho}" stroke-linecap="round"/>`).join('');
  const copa = [[256, 104, 0, 3.4, 1], [214, 112, -48, 2.9, 0], [298, 112, 48, 2.9, 0], [234, 84, -20, 2.7, 2], [280, 84, 22, 2.7, 2]].map((h) => hoja(...h)).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
    <g stroke="#fff" stroke-width="44" stroke-linejoin="round" stroke-linecap="round" fill="#fff">${b('#fff', 78)}<path d="${CUERPO}"/>${copa.replaceAll(/fill="[^"]+"/g, 'fill="#fff" stroke-width="13"')}${delante.replaceAll(/(fill|stroke)="[^"n][^"]*"/g, '$1="#fff"')}</g>
    ${detras}${b(TINTA, 46)}${b('#fff', 28)}
    <path d="${CUERPO}" fill="#fff" stroke="${TINTA}" stroke-width="10" stroke-linejoin="round"/>
    <path d="M352 168C378 206 368 262 354 310C338 362 336 420 314 432C304 436 300 424 298 404C318 372 316 330 334 288C346 256 356 212 352 168Z" fill="#cfe6f2"/>
    <path d="${BUFANDA}" fill="${CORTEZA}" stroke="${TINTA}" stroke-width="8" stroke-linejoin="round"/>
    <path d="M150 300C190 318 226 292 276 306M166 318C204 332 236 308 288 312M300 304C330 312 350 304 370 298" fill="none" stroke="${LAMINA}" stroke-width="6" stroke-linecap="round"/>
    <path d="M176 326C172 356 182 376 170 398C192 392 204 366 200 334Z" fill="${LAMINA}" stroke="${TINTA}" stroke-width="7" stroke-linejoin="round"/>
    ${copa}
    <g fill="#f3a98a" opacity=".75"><ellipse cx="184" cy="240" rx="18" ry="12"/><ellipse cx="328" cy="240" rx="18" ry="12"/></g>
    ${cara}${delante}</svg>`;
};
const ojos = `<g fill="${TINTA}"><ellipse cx="214" cy="212" rx="13" ry="18"/><ellipse cx="298" cy="212" rx="13" ry="18"/></g><g fill="#fff"><circle cx="219" cy="205" r="5"/><circle cx="303" cy="205" r="5"/></g>`;
const ojosFelices = `<g fill="none" stroke="${TINTA}" stroke-width="10" stroke-linecap="round"><path d="M198 216Q214 194 230 216"/><path d="M282 216Q298 194 314 216"/></g>`;
const sonrisa = `<path d="M232 238Q256 264 280 238" fill="none" stroke="${TINTA}" stroke-width="9" stroke-linecap="round"/>`;
const risa = `<path d="M228 234H284Q280 268 256 268Q232 268 228 234Z" fill="${HONDA}" stroke="${TINTA}" stroke-width="8" stroke-linejoin="round"/><path d="M240 256Q256 246 272 256Q266 265 256 265Q246 265 240 256Z" fill="#f3a98a"/>`;
const aire = (d) => `<path d="${d}" fill="none" stroke="${CORTEZA}" stroke-width="9" stroke-linecap="round"/>`;
const chispa = (x, y, r) => `<path d="M${x} ${y - r}Q${x + r * 0.18} ${y - r * 0.18} ${x + r} ${y}Q${x + r * 0.18} ${y + r * 0.18} ${x} ${y + r}Q${x - r * 0.18} ${y + r * 0.18} ${x - r} ${y}Q${x - r * 0.18} ${y - r * 0.18} ${x} ${y - r}Z" fill="#f2b134" stroke="${TINTA}" stroke-width="6" stroke-linejoin="round"/>`;
// Riéndose, con los ojos apretados, lágrimas y las manos en la panza.
const ojosRisa = `<g fill="none" stroke="${TINTA}" stroke-width="11" stroke-linecap="round" stroke-linejoin="round"><path d="M196 200L228 212L198 228"/><path d="M316 200L284 212L314 228"/></g>`;
const carcajada = `<path d="M218 236H294Q292 288 256 288Q220 288 218 236Z" fill="${HONDA}" stroke="${TINTA}" stroke-width="9" stroke-linejoin="round"/><path d="M232 268Q256 252 280 268Q274 284 256 284Q238 284 232 268Z" fill="#f3a98a"/>`;
const lagrima = (x, y, giro) => `<path d="M0 -24C12 -6 17 2 17 11A17 17 0 0 1 -17 11C-17 2 -12 -6 0 -24Z" transform="translate(${x} ${y}) rotate(${giro})" fill="#8fd0ef" stroke="${TINTA}" stroke-width="7" stroke-linejoin="round"/>`;
const manos = (d1, d2) => `<g fill="none" stroke-linecap="round"><path d="${d1}" stroke="${TINTA}" stroke-width="46"/><path d="${d2}" stroke="${TINTA}" stroke-width="46"/><path d="${d1}" stroke="#fff" stroke-width="28"/><path d="${d2}" stroke="#fff" stroke-width="28"/></g>`;
const CORAZON = 'M256 404C190 358 170 326 184 296C198 268 236 270 256 300C276 270 314 268 328 296C342 326 322 358 256 404Z';

const stickers = {
  saludo: pinta({ brazos: [brazo('M372 262C412 246 432 206 436 158'), brazo('M140 268C108 284 98 312 106 342')], cara: ojos + risa, delante: aire('M470 128Q484 150 478 176') + aire('M404 118Q392 136 394 158') }),
  animo: pinta({ brazos: [brazo('M372 270C410 300 392 350 330 352'), brazo('M140 270C102 300 120 350 182 352')], cara: ojosFelices + sonrisa,
    delante: `<path d="${CORAZON}" fill="#e2573a" stroke="${TINTA}" stroke-width="10" stroke-linejoin="round"/><path d="M206 304Q212 288 230 290" fill="none" stroke="#fff" stroke-width="9" stroke-linecap="round"/>` + manos('M352 350Q332 356 318 344', 'M160 350Q180 356 194 344') }),
  risa: pinta({ brazos: [brazo('M372 262C420 284 414 346 350 352'), brazo('M140 262C92 284 98 346 162 352')], cara: ojosRisa + carcajada,
    delante: manos('M352 350Q326 356 304 342', 'M160 350Q186 356 208 342') + lagrima(118, 176, 52) + lagrima(394, 176, -52) + aire('M60 236Q44 262 52 290') + aire('M452 236Q468 262 460 290') }).replace('viewBox="0 0 512 512">', 'viewBox="0 0 512 512"><g transform="rotate(-7 256 280)">').replace('</svg>', '</g></svg>'),
  adios: pinta({ brazos: [brazo('M140 262C100 246 80 206 76 158'), brazo('M372 268C404 284 414 312 406 342')], cara: ojosFelices + risa, delante: aire('M42 128Q28 150 34 176') + aire('M108 118Q120 136 118 158') + chispa(436, 150, 30) + chispa(398, 92, 18) }),
};

// ---------------------------------------------------------------- El fondo de las tarjetas: el letrero que cuelga del quinual
const rama = tronco([[0, -60, 66], [10, 200, 56], [-8, 520, 44], [12, 820, 34], [-2, 1080, 22], [6, 1260, 12]], 11, 40);
const RAMILLETES = [[60, 50, 160, 62, 90, 4], [330, 62, 120, 40, 54, 7], [600, 36, 120, 38, 50, 3], [850, 60, 120, 42, 56, 9], [1110, 46, 170, 64, 96, 5]]; // x, y, ancho, alto, cuántas hojas, semilla
const tarjeta = (alto, extra) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 ${alto}" width="1200" height="${alto}">
  <defs><linearGradient id="c" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#8fd0ef"/><stop offset="1" stop-color="#d9f0fa"/></linearGradient><clipPath id="r"><path d="${rama.contorno}"/></clipPath></defs>
  <path d="M0 0H1200V${alto}H0Z" fill="url(#c)"/>
  <path d="M0 ${alto - 128}C160 ${alto - 190} 320 ${alto - 170} 480 ${alto - 118}C680 ${alto - 178} 900 ${alto - 196} 1200 ${alto - 116}V${alto}H0Z" fill="#8fbfa5"/>
  <path d="M0 ${alto - 74}C260 ${alto - 124} 520 ${alto - 92} 760 ${alto - 70}C920 ${alto - 104} 1080 ${alto - 98} 1200 ${alto - 78}V${alto}H0Z" fill="#2f7355"/>
  <g transform="translate(1210 84) rotate(90)"><path d="${rama.contorno}" fill="${HONDA}"/>${rama.capas.map((x) => `<path d="${x.forma}" fill="${TONOS[(x.tono + 1) % 4]}"/><path d="${curva(x.filo)}" fill="none" stroke="#f7c9ad" stroke-width="2.4" stroke-linecap="round"/>`).join('')}<path clip-path="url(#r)" d="${rama.sombra}" fill="#4a1a0c" opacity=".3"/></g>
  ${RAMILLETES.map((x) => `<ellipse cx="${x[0]}" cy="${x[1]}" rx="${x[2] * 0.86}" ry="${x[3] * 0.8}" fill="#17463a"/>` + hojas(...x).map((h) => `<path d="${HOJA}" transform="translate(${h.x} ${h.y}) rotate(${h.g}) scale(${h.e * 1.5})" fill="${VERDES[h.t]}"/>`).join('')).join('')}
  <g stroke="${PAPEL}" stroke-width="9" stroke-dasharray="13 7"><path d="M230 120V212M970 120V212"/></g>
  <rect x="80" y="206" width="1040" height="${alto - 330}" rx="34" fill="#fff" stroke="${HONDA}" stroke-width="14"/>
  <path d="M87 240a27 27 0 0 1 27-27H1086a27 27 0 0 1 27 27V328H87Z" fill="${PAPEL}"/>
  ${LOGO.replace('<svg', '<svg x="990" y="221" width="98" height="98"')}${extra}</svg>`;
const tarjetas = {
  cita: tarjeta(860, `<rect x="132" y="376" width="330" height="312" rx="26" fill="${PAPEL}"/><path d="M132 402a26 26 0 0 1 26-26H436a26 26 0 0 1 26 26V452H132Z" fill="${CORTEZA}"/>`),
  precios: tarjeta(1240, ''),
};

for (const [nombre, svg] of Object.entries(stickers)) await sharp(Buffer.from(svg), { density: 96 }).resize(512, 512).webp({ quality: 90 }).toFile(destino(`${nombre}.webp`));
for (const [nombre, svg] of Object.entries(tarjetas)) await sharp(Buffer.from(svg)).png({ palette: true, quality: 92 }).toFile(destino(`tarjeta-${nombre}.png`));
console.log('Listo: nodo-telegram/gestos');
