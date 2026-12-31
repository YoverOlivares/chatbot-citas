# Contribuir

Toda mejora es bienvenida: un error corregido, un canal nuevo, un prompt que te funcionó o una frase más clara en las guías. Se puede escribir en español o en inglés.

## Por dónde empezar

- **¿Algo no funciona?** Abre un *issue* con lo que hiciste, lo que esperabas y lo que pasó. **Sin claves, teléfonos ni conversaciones de personas reales.**
- **¿Conectaste WhatsApp de verdad?** Cuéntalo, salga bien o mal. Es lo que más hace falta.
- **¿Lo adaptaste a otro negocio, canal o lenguaje?** Comparte el prompt que usaste en `prompts/`, con lo que tuviste que corregir a mano.
- **¿Quieres algo grande?** Abre primero un *issue* para conversarlo.

## Cómo enviar un cambio

1. Haz un *fork* y una rama.
2. Lee las reglas que no se rompen en [AGENTS.md](AGENTS.md). Valen igual para personas que para agentes.
3. Escribe la prueba antes que el cambio. Si es una regla, va en `base-de-datos/07-pruebas.sql`.
4. Si cambiaste un flujo en el editor de n8n, tráelo a la carpeta con `herramientas/exportar.sh`.
5. Comprueba que `herramientas/probar.sh` termina en `Todo bien.` GitHub lo repite en cada *pull request*.
6. En el *pull request*, di qué cambia para la persona que conversa, cómo lo probaste y qué no pudiste probar.

Si cambiaste las instrucciones de la IA, corre también **Citas · Pruebas** en n8n y pega el resumen: cuántas de las 68 conversaciones salieron bien, y con qué modelo.

## Con ayuda de un agente

````text
Quiero proponer esta mejora al proyecto: [describe el problema y para quién lo es].

Lee AGENTS.md y docs/arquitectura.md. Antes de escribir código:
1. Dime si ya existe algo que lo resuelva, y qué archivos habría que tocar.
2. Escribe la prueba que hoy falla y muéstramela.

Después haz el cambio más pequeño que la haga pasar. No arregles otras cosas de paso: si ves algo, anótalo aparte.
Termina con herramientas/probar.sh en "Todo bien." y redacta el texto del pull request, con lo que no pudiste probar.
````

## Un problema de seguridad

No lo publiques en un *issue*. Avísalo en privado desde la pestaña **Security** del repositorio, con **Report a vulnerability**.
