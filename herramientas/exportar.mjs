// Recibe los flujos como los exporta n8n y guarda los de este proyecto en flujos/, sin fechas ni datos de tu instalación.
// Lo usa herramientas/exportar.sh.
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

const exportados = new Map(JSON.parse(readFileSync(0, 'utf8')).map((f) => [f.id, f]));
// Las claves van en el mismo orden que ya tenían, para que "git diff" solo muestre lo que cambió.
const enOrden = (nuevo, viejo) => {
  if (Array.isArray(nuevo)) return nuevo.map((x, i) => enOrden(x, (x?.name && Array.isArray(viejo) && viejo.find((v) => v?.name === x.name)) || viejo?.[i]));
  if (!nuevo || typeof nuevo !== 'object') return nuevo;
  const claves = [...Object.keys(viejo ?? {}).filter((k) => k in nuevo), ...Object.keys(nuevo).filter((k) => !(k in (viejo ?? {})))];
  return Object.fromEntries(claves.map((k) => [k, enOrden(nuevo[k], viejo?.[k])]));
};
for (const archivo of readdirSync('flujos')) {
  const viejo = JSON.parse(readFileSync(`flujos/${archivo}`, 'utf8'));
  const nuevo = exportados.get(viejo.id);
  if (!nuevo) { console.log(`${archivo}: no está en n8n, queda como estaba`); continue; }
  const { name, nodes, connections, settings } = nuevo;
  // Los nodos, en el orden de antes; los nuevos, al final.
  const lugar = new Map(viejo.nodes.map((n, i) => [n.name, i]));
  nodes.sort((a, b) => (lugar.get(a.name) ?? 1e6) - (lugar.get(b.name) ?? 1e6));
  const texto = JSON.stringify(enOrden({ ...viejo, name, nodes, connections, settings }, viejo), null, 2) + '\n';
  const cambio = texto !== readFileSync(`flujos/${archivo}`, 'utf8');
  if (cambio) writeFileSync(`flujos/${archivo}`, texto);
  console.log(`${archivo}: ${cambio ? 'actualizado' : 'sin cambios'}`);
}
execFileSync(process.execPath, ['herramientas/instrucciones.mjs']);
