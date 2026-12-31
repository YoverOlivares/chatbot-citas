// Lo que está en instrucciones/ tiene que ser lo mismo que lee la IA en los flujos.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { archivos } from '../herramientas/instrucciones.mjs';

for (const [ruta, texto] of Object.entries(archivos)) {
  test(`${ruta} está al día`, () => {
    assert.equal(readFileSync(new URL(`../${ruta}`, import.meta.url), 'utf8'), texto, 'Corre: node herramientas/instrucciones.mjs');
  });
}
