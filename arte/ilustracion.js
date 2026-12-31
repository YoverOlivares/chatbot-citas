// Dibujo por código: corteza del quinual, hojas y bordes rasgados. Mismo resultado en cada compilación.
export const azar = (semilla) => () => {
  semilla = (semilla * 16807) % 2147483647;
  return (semilla - 1) / 2147483646;
};
const n = (x) => Math.round(x * 10) / 10;
export const puntos = (p) => 'M' + p.map(([x, y]) => `${n(x)} ${n(y)}`).join('L') + 'Z';

// Curva suave que pasa por los puntos (Catmull-Rom).
export const curva = (p, cerrar = false) => {
  const q = cerrar ? [p.at(-1), ...p, p[0], p[1]] : [p[0], ...p, p.at(-1)];
  let d = `M${n(q[1][0])} ${n(q[1][1])}`;
  for (let i = 1; i < q.length - 2; i++) {
    const [a, b, c, e] = [q[i - 1], q[i], q[i + 1], q[i + 2]];
    d += `C${n(b[0] + (c[0] - a[0]) / 6)} ${n(b[1] + (c[1] - a[1]) / 6)} ${n(c[0] - (e[0] - b[0]) / 6)} ${n(c[1] - (e[1] - b[1]) / 6)} ${n(c[0])} ${n(c[1])}`;
  }
  return d + (cerrar ? 'Z' : '');
};

// Borde de papel rasgado de izquierda a derecha.
export const rasgado = (ancho, alto, pasos, semilla, base = 0) => {
  const r = azar(semilla), fase = r() * 6.28, p = [];
  for (let i = 0; i <= pasos; i++) {
    const x = (i / pasos) * ancho;
    const onda = Math.sin(fase + (i / pasos) * 9) * 0.28 + Math.sin(fase * 2 + (i / pasos) * 23) * 0.16;
    p.push([x, base + alto * (0.5 + onda + (r() - 0.5) * 0.34)]);
  }
  return p;
};

// Tronco: eje central con ancho, cortado en láminas que se despegan.
export const tronco = (eje, laminas, semilla) => {
  const r = azar(semilla);
  const en = (t) => {
    const k = t * (eje.length - 1), i = Math.min(Math.floor(k), eje.length - 2), f = k - i, s = f * f * (3 - 2 * f);
    const [a, b] = [eje[i], eje[i + 1]];
    return a.map((v, j) => v + (b[j] - v) * s);
  };
  const borde = (t, lado, extra = 0) => {
    const [x, y, w] = en(t);
    return [x + lado * (w / 2 + extra), y];
  };
  const contorno = [];
  for (let i = 0; i <= 40; i++) contorno.push(borde(i / 40, -1));
  for (let i = 40; i >= 0; i--) contorno.push(borde(i / 40, 1));
  const capas = [];
  for (let i = 0; i < laminas; i++) {
    // i = 0 es la de abajo; las de arriba tapan a las de abajo.
    const t0 = 1 - i / laminas + 0.01, t1 = Math.max(0, 1 - (i + 1.9) / laminas);
    const sale = [6 + r() * 20, 6 + r() * 20], cae = [r() * 26, r() * 26];
    const p = [borde(t1, -1), borde((t0 + t1) / 2, -1, 1)];
    const [, y0] = en(t0), izq = borde(t0, -1, sale[0]), der = borde(t0, 1, sale[1]);
    const filo = [];
    const pasos = 9;
    for (let k = 0; k <= pasos; k++) {
      const f = k / pasos;
      filo.push([izq[0] + (der[0] - izq[0]) * f, y0 + cae[0] * (1 - f) + cae[1] * f + Math.sin(f * 7 + i) * 7 + (r() - 0.5) * 15]);
    }
    capas.push({ filo, forma: puntos([...p, ...filo, borde((t0 + t1) / 2, 1, 1), borde(t1, 1)]), tono: Math.floor(r() * 4) });
  }
  // La luz viene de la izquierda: el costado derecho queda en sombra.
  const sombra = [];
  for (let i = 0; i <= 40; i++) sombra.push(borde(i / 40, 0.3 + Math.sin(i / 5) * 0.07));
  for (let i = 40; i >= 0; i--) sombra.push(borde(i / 40, 1, 40));
  return { contorno: puntos(contorno), sombra: puntos(sombra), capas };
};

// Ramillete: hojas pequeñas alrededor de un centro, más densas al medio.
export const hojas = (cx, cy, rx, ry, cuantas, semilla) => {
  const r = azar(semilla);
  return Array.from({ length: cuantas }, () => {
    const a = r() * 6.283, d = Math.sqrt(r());
    return { x: n(cx + Math.cos(a) * rx * d), y: n(cy + Math.sin(a) * ry * d), g: Math.round((a * 180) / Math.PI + (r() - 0.5) * 90), e: n(0.7 + r() * 0.7), t: Math.floor(r() * 3) };
  }).sort((p, q) => p.y - q.y);
};
