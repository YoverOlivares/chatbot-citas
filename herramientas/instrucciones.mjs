// Copia a instrucciones/ lo que la IA lee en los flujos: sus instrucciones, en texto normal, y sus herramientas.
// Se corre después de cambiar flujos/asistente.json. herramientas/exportar.sh ya lo hace.
//   node herramientas/instrucciones.mjs
import { readFileSync, writeFileSync } from 'node:fs';

const carpeta = new URL('../', import.meta.url);
const { nodes } = JSON.parse(readFileSync(new URL('flujos/asistente.json', carpeta), 'utf8'));
const parametros = (nombre) => nodes.find((n) => n.name === nombre).parameters;
// Los huecos quedan como {{contexto}}, sin lo propio de n8n.
const limpio = (texto) => texto.replace(/^=/, '').replace(/\{\{ \$json\.(\w+) \}\}/g, '{{$1}}').trim() + '\n';

const herramientas = nodes.filter((n) => n.type === 'n8n-nodes-base.postgresTool').map(({ name, parameters }) => {
  const datos = [...parameters.options.queryReplacement.matchAll(/\$fromAI\('(\w+)', '([^']*)', '(\w+)'\)/g)].map(([, campo, description, type]) => [campo, { type, description }]);
  return {
    name,
    description: parameters.toolDescription,
    parameters: { type: 'object', properties: Object.fromEntries(datos), required: datos.map(([campo]) => campo), additionalProperties: false },
    sql: parameters.query.replace(' AS resultado;', ''),
    // En el orden de $1, $2... El contacto lo pone el programa, nunca la IA.
    valores: [...(parameters.options.queryReplacement.includes("$('Turno')") ? ['contacto'] : []), ...datos.map(([campo]) => campo)],
  };
});

export const archivos = {
  'instrucciones/asistente.md': limpio(parametros('Asistente').options.systemMessage),
  'instrucciones/vuelve-en-serio.md': limpio(parametros('¿Vuelve en serio?').messages.messageValues[0].message),
  'instrucciones/herramientas.json': JSON.stringify(herramientas, null, 2) + '\n',
};
if (process.argv[1]?.endsWith('instrucciones.mjs')) for (const [ruta, texto] of Object.entries(archivos)) writeFileSync(new URL(ruta, carpeta), texto);
