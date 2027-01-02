-- Reglas del chatbot. Se ejecuta dentro de chatbot_citas, como superusuario.
-- Se puede volver a ejecutar para actualizar las funciones sin tocar los datos.
--
-- La IA solo conversa y propone. Lo que no puede fallar vive aquí:
--   * qué mensajes se responden y cuáles no (bucles, repetidos, abuso);
--   * qué horas existen, y que dos citas no se crucen;
--   * que nada se registre sin que el paciente lo confirme en otro mensaje;
--   * que el asistente no diga que hizo algo que no hizo.

\set ON_ERROR_STOP on
SET ROLE citas_dueno;

-- ===========================================================================
-- Ayudas de texto y tiempo
-- ===========================================================================

-- Las pruebas fijan la hora con: SET citas.ahora = '2026-12-28 08:00-05'.
CREATE OR REPLACE FUNCTION ahora() RETURNS timestamptz LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('citas.ahora', true), '')::timestamptz, now());
$$;

CREATE OR REPLACE FUNCTION normalizar(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT translate(lower(coalesce(p, '')), 'áàâãäéèêëíìîïóòôõöúùûüñç’‘´`', 'aaaaaeeeeiiiiooooouuuunc''''''''' );
$$;

CREATE OR REPLACE FUNCTION dia_texto(p date) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT (ARRAY['lunes','martes','miércoles','jueves','viernes','sábado','domingo'])[extract(isodow FROM p)::int]
      || ' ' || extract(day FROM p)::int || ' de '
      || (ARRAY['enero','febrero','marzo','abril','mayo','junio','julio','agosto',
                'septiembre','octubre','noviembre','diciembre'])[extract(month FROM p)::int];
$$;

CREATE OR REPLACE FUNCTION hora_texto(p time) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT to_char(p, 'FMHH12:MI') || CASE WHEN p < time '12:00' THEN ' a. m.' ELSE ' p. m.' END;
$$;

CREATE OR REPLACE FUNCTION saludo() RETURNS text LANGUAGE sql STABLE SET timezone FROM CURRENT AS $$
  SELECT CASE WHEN h BETWEEN 5 AND 11 THEN 'Buenos días' WHEN h BETWEEN 12 AND 18 THEN 'Buenas tardes' ELSE 'Buenas noches' END
  FROM (SELECT extract(hour FROM ahora())) AS x(h);
$$;

CREATE OR REPLACE FUNCTION momento_texto(p timestamptz) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT dia_texto(p::date) || ', ' || hora_texto(p::time);
$$;

CREATE OR REPLACE FUNCTION mayuscula(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT m[1] || upper(m[2]) || m[3] FROM regexp_match(p, '^([¿¡]?)(.)(.*)$') AS m;
$$;

-- "3:00 p. m." ya termina en punto.
CREATE OR REPLACE FUNCTION con_punto(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN right(p, 1) = '.' THEN p ELSE p || '.' END;
$$;

CREATE OR REPLACE FUNCTION precio_texto(s servicios) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN s.precio_desde THEN 'desde ' ELSE '' END || cfg.moneda || ' '
      || CASE WHEN s.precio = trunc(s.precio) THEN trunc(s.precio)::int::text ELSE s.precio::text END
  FROM configuracion cfg;
$$;

-- Cambia por un espacio normal los caracteres de control (menos los saltos de línea) y los espacios raros, quita los invisibles, tapa números de tarjeta y corta los textos enormes.
CREATE OR REPLACE FUNCTION limpiar_entrada(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT btrim(left(regexp_replace(regexp_replace(regexp_replace(coalesce(p, ''), '[\u200B\u2060\uFEFF\u202A-\u202E\u2066-\u2069]', '', 'g'), '[\x01-\x09\x0B-\x1F\x7F\u00A0\u2000-\u200A\u202F\u205F\u3000]', ' ', 'g'),
    '\m\d(?:[ -]?\d){12,18}\M', '[número oculto]', 'g'), 1500), E' \n');
$$;

CREATE OR REPLACE FUNCTION limpiar_nombre(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT nullif(left(btrim(regexp_replace(coalesce(p, ''), '[^[:alpha:] .''-]', '', 'g')), 60), '');
$$;

-- WhatsApp no interpreta Markdown y el tono de la clínica es sin emojis.
CREATE OR REPLACE FUNCTION limpiar_respuesta(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT btrim(left(
    regexp_replace(
      regexp_replace(
        regexp_replace(
          regexp_replace(
            regexp_replace(coalesce(p, ''), '[\U0001F000-\U0001FAFF\u2600-\u27BF\u2B00-\u2BFF\uFE0F\u200B-\u200D\u2060\uFEFF]', '', 'g'),
          '\*\*|__|`', '', 'g'),
        '^[ \t]*#{1,6}[ \t]+', '', 'gn'),
      '^[ \t]*[*•][ \t]+', '- ', 'gn'),
    '\n{3,}', E'\n\n', 'g'),
  1500), E' \n\t');
$$;

CREATE OR REPLACE FUNCTION leer_fecha(p text) RETURNS date LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF p ~ '^\d{4}-\d{2}-\d{2}$' THEN RETURN p::date; END IF;
  RETURN NULL;
EXCEPTION WHEN data_exception THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION leer_hora(p text) RETURNS time LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF p ~* '^\d{1,2}:\d{2}(:\d{2})?\s*([ap]\.?\s*m\.?)?$' THEN
    RETURN regexp_replace(lower(p), '[. ]', '', 'g')::time;
  END IF;
  RETURN NULL;
EXCEPTION WHEN data_exception THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION rechazo(p_error text, p_mensaje text, p_extra jsonb DEFAULT '{}')
RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_build_object('ok', false, 'error', p_error, 'mensaje', p_mensaje) || p_extra;
$$;

-- ===========================================================================
-- Lectura del lenguaje: frases cortas que no conviene dejarle a la IA
-- ===========================================================================

-- "gracias", "ok, perfecto", "listo". No incluye saludos ni preguntas.
CREATE OR REPLACE FUNCTION es_cortesia(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT p !~ '[?¿]'
     AND btrim(regexp_replace(normalizar(p), '[^a-z]+', ' ', 'g')) ~
         '^((muchas |mil |muy )?gracias|muy amable|okey|oki|ok|listo|ya|vale|perfecto|de acuerdo|bueno|genial|excelente|entendido|chau|adios|hasta luego|hasta pronto|nos vemos|igualmente|a usted|(j+[aeiu]+)+j*|(ha)+h?|lol|xd+| )*$';
$$;

-- ===========================================================================
-- Ritmo y límites de la conversación. Nada de esto usa la IA, así que no gasta.
-- ===========================================================================

CREATE OR REPLACE FUNCTION es_saludo(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT t ~ '^\W*(hola+|ola|holis?|alo|buen[oa]?s?( dias?| tardes?| noches?)?|que tal|saludos|disculp[ae]|oiga|oye|mir[ae]|(tengo |le hago |hago )?una (consulta|pregunta|duda)|[ ,.!])+\W*$'
  FROM (SELECT normalizar(p)) AS x(t);
$$;

-- Con qué reaccionar a un "ok", un "gracias" o una risa que no necesitan respuesta.
CREATE OR REPLACE FUNCTION reaccion_para(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN t ~ '(j+[aeiu]+){2,}|(ha){2,}|\m(lol|xd+)\M' THEN '😁' WHEN t ~ 'gracias|amable|chau|adios|hasta' THEN '❤' ELSE '👍' END
  FROM (SELECT normalizar(p)) AS x(t);
$$;

-- ¿Va a seguir escribiendo? Lo estima por cómo termina el mensaje y por la costumbre de esta persona.
CREATE OR REPLACE FUNCTION segundos_de_espera(p_contacto text, p_texto text) RETURNS numeric
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_normal   numeric := (SELECT segundos_espera FROM configuracion);
  t          text    := btrim(normalizar(p_texto));
  v_palabras integer := cardinality(regexp_split_to_array(t, '\s+'));
  v_completo boolean := false;
  v_ritmo    numeric;
  v_espera   numeric;
  v_desde    timestamptz;
BEGIN
  -- Un chat web sabe cuándo la persona dejó de escribir: ya esperó por su lado. Y quien pulsa un botón no agrega nada.
  IF p_contacto LIKE 'web:%' OR p_texto IN ('Sí, confirmo', 'No, quiero cambiar algo', 'Sí, ahí estaré', 'Necesito cambiarla') THEN
    RETURN 0.3;
  END IF;

  IF p_texto ~ '(,|:|;|…|\.\.|-|\()\s*$'  -- quedó a medias
     OR (v_palabras > 1 AND t ~ '\m(y|e|o|u|ni|pero|porque|pues|que|para|por|con|sin|de|del|a|al|el|la|los|las|un|una|unos|unas|mi|mis|su|en|es|son|cuando|como|entonces|tambien|ademas|osea|quiero|quisiera|queria|necesito|tengo|me|le|se|muy|hasta|desde|sobre|entre)$') THEN
    v_espera := v_normal * 2.5;
  ELSIF es_saludo(p_texto) THEN
    v_espera := v_normal * 2;    -- solo saludó: ahora viene la pregunta
  ELSE
    v_completo := length(t) >= 140 OR t ~ '\m(por ?favor|porfa|xfa|gracias)\W*$'
      OR (v_palabras >= 3 AND (p_texto ~ '[.!?)]\s*$' OR t ~ '^\W*(cuanto|cuando|donde|como|cual|que|a que|hasta que|atienden|tienen|hacen|hay|puedo|se puede|pueden|me pueden)\M'));
    v_espera := v_normal * CASE WHEN v_completo THEN 0.6 ELSE 1 END;
  END IF;

  -- Su costumbre: cuánto suele tardar entre un mensaje y el siguiente cuando escribe por partes.
  SELECT avg(d.segundos) INTO v_ritmo
  FROM (SELECT extract(epoch FROM u.creado_en - lag(u.creado_en) OVER w) AS segundos, u.direccion, lag(u.direccion) OVER w AS antes
          FROM (SELECT * FROM mensajes m WHERE m.contacto_id = p_contacto
                   AND m.creado_en > coalesce((SELECT c.reiniciado_en FROM contactos c WHERE c.id = p_contacto), '-infinity')
                   AND m.tipo <> 'audio'  -- grabar tarda más que escribir
                 ORDER BY m.id DESC LIMIT 40) u
        WINDOW w AS (ORDER BY u.id)) d
  WHERE d.direccion = 'entrada' AND d.antes = 'entrada' AND d.segundos BETWEEN 0.5 AND 12
  HAVING count(*) >= 2;
  IF v_ritmo IS NOT NULL THEN
    v_espera := greatest(v_espera, least(v_ritmo * 1.4, v_normal * CASE WHEN v_completo THEN 1.4 ELSE 2.5 END));
  END IF;

  -- Pero nadie espera más de 25 segundos desde su primer mensaje.
  SELECT min(m.creado_en) INTO v_desde FROM mensajes m WHERE m.contacto_id = p_contacto AND m.estado = 'pendiente';
  RETURN round(least(v_espera, greatest(0.5, 25 - coalesce(extract(epoch FROM ahora() - v_desde), 0))), 1);
END $$;

-- Lo que falta para que termine de escribir lo último que mandó.
CREATE OR REPLACE FUNCTION segundos_que_faltan(p_contacto text) RETURNS numeric LANGUAGE sql STABLE AS $$
  SELECT round(greatest(0, coalesce(extract(epoch FROM max(m.listo_en) - ahora()), 0)) + 0.3, 1)
  FROM mensajes m WHERE m.contacto_id = p_contacto AND m.estado = 'pendiente';
$$;

-- ¿Tiene que ver con el negocio? Sirve para volver a atender a quien quedó en visto, sin preguntarle a la IA.
-- Aquí va lo que vale para cualquiera que dé citas. Lo propio de cada rubro está en configuracion.palabras.
CREATE OR REPLACE FUNCTION habla_del_negocio(p text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT t ~ ('\m(' || concat_ws('|', 'citas?\M|agend|reserv|turno|consult|precio|cuest|costo|horario|atiend|atenc|abren|cierran|direccion|ubica|pag(o|ar)\M|tarjeta|estaciona|emergenc|urgen|cancel|reprogram|confirm|recepcion|reclamo', nullif(cfg.palabras, '')) || ')')
      OR EXISTS (SELECT 1 FROM servicios s WHERE s.activo AND position(split_part(normalizar(s.nombre), ' ', 1) IN t) > 0)
  FROM configuracion cfg, (SELECT normalizar(p)) AS x(t);
$$;

-- Ideas de muerte o de hacerse daño, en español, portugués e inglés. "Me muero de hambre" o "me quiero morir de vergüenza"
-- son formas de hablar y se apartan antes. Para que reconozca otra frase, se agrega una alternativa en su grupo.
CREATE OR REPLACE FUNCTION quiere_morir(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT regexp_replace(t, '\m(mori|muer|murie|morr|mat(o|ar|arme|ando)|die|dying)\w*( me)? (del?|por|of|from) (?!(la )?(verdad|una vez|trist|depre|soled|angust))(la |el |un[oa]?s? )?\w+', ' ', 'g') ~ (
    -- Querer morir
    '\m(quier[oe]|quisiera|prefier[oe]|prefer\w+|deseo|ganas|gustaria|voy a|pienso|quero|queria|vou|vontade|penso)\M.{0,15}\m(morir|morrer)(me|se)?\M|\mojala\M.{0,12}\mm(urier|uert)\w+|\m(estar|estaria|estuviera|melhor) m(ue|o)rt[oa]\M'
    -- Matarse
    '|(?<!\mvai )\mme (quiero |quisiera |voy a |pienso |puedo )?mat(o|ar)\M|\mmatar(me|se)\M|\mse (quiere|quiso|va a|intento) (matar|ahorcar)\M|\msuicid\w*|\mahorcar(me|se)\M'
    '|\m(acabar|terminar|fin|quitar\w*|sacar\w*|tirar)\M.{0,12}\m(la|mi|su|esta|minha) (propi[oa] |propria )?vida\M|\m(tirar|lanzar|arrojar|aventar|pular)(me|se)?\M.{0,15}\m(puente|edificio|balcon|ventana|techo|tren|ponte|predio)\M'
    -- No querer vivir
    '|\mn(o|ao) (quiero|quero|deseo|puedo|aguanto|vale la pena|tiene sentido|tengo ganas de|tenho vontade de)( ya| mas| mais)?( seguir| continuar)? (viv\w+|estar viv[oa]|exist\w+|despertar)\M|\mdejar de (vivir|existir)\M|\mpara que vivo\M|\m(mejor|melhor) (sin mi|sem mim)\M'
    -- Hacerse daño
    '|\m(hacer|hice|hago|haciendo|fazer)(me|se)? (mucho )?(dano|mal a mim)\M|\mcort\w* (las |los |mis |os |meus )?(venas|munecas|brazos|pulsos)\M|\msobredosis\M|\m(tom|trag|beb)\w+ (veneno|lejia|raticida)\M'
    '|\m(tom|trag|engol)\w+\M.{0,12}\m(tod[oa]s|monton|much[oa]s|frasco|caja|demasiad[oa]s)\M.{0,12}\m(pastillas|comprimidos|remedios)\M'
    -- Inglés
    '|\m(kill|hurt|harm|cut)(ing|ting)? (my|him|her) ?self\M|\m(end|ending|take|taking) my (own )?life\M|\m(want|wanna|going|ready)( to)? (die|be dead)\M|\m(don''?t|not) (want to|wanna) (live|be alive|exist|wake up)\M|\m(better off|rather be|wish i (was|were)) dead\M|\moverdos\w*|\mbetter off without me\M|\m(cut|slit)\w* my (wrists?|veins)\M|\m(swallow|take|took)\w* .{0,12}\m(all|bottle)\M.{0,12}\mpills\M')
  FROM (SELECT regexp_replace(normalizar(p), '\mk(ier|isier)', 'qu\1', 'g')) AS x(t);
$$;

-- Lo que no puede esperar. Ante la duda, sí: lo peor que pasa es un aviso de más.
CREATE OR REPLACE FUNCTION es_emergencia(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT quiere_morir(p)
    OR t ~ (
      -- Respirar y tragar
      '\mn(o|ao) (me |le )?(puedo|puede|logr[oa]|consigo|consegue|posso|pode) (ni |bien |casi )?(r+espirar|tragar|engolir)\M|\mn(o|ao) r+espir(o|a|amos)\M|\m(cuesta|dificultad|dificil|dificuldade|problemas|trouble|hard|struggling)\M.{0,12}\m(r+espir|trag|engol|breath|swallow)\w*'
      '|\m(me|se)( estoy| esta)? (ahog|asfixi)\w+\M(?! de (la )?risa)|\mahogando\M|\msufoc\w+|\m(atragant|engasg)\w+|\mchoking\M|\mfalta (el |de |o )?a(ire|r)\M|\m(can''?t|cannot) (breathe|swallow)\M|\mshort(ness)? of breath\M'
      '|\m(cierra|cerro|cerrando|cerrada|hinch\w+|inch\w+|inflam\w+|fechando|closing|swelling|swollen)\M.{0,15}\m(garganta|lengua|lingua|cuello|throat|tongue)\M|\m(garganta|lengua|lingua|cuello|throat|tongue)\M.{0,15}\m(cierra|cerrando|hinch\w+|inch\w+|fechando|closing|swelling|swollen)\M|\malergica\M|\manafil\w+|\mallergic reaction\M'
      -- Perder el conocimiento, el corazón
      '|\m(desmay|desmai|convuls|inconsci)\w+|\mperd\w+ (el |la |a |o )?(conocimiento|con?s?ciencia)\M|\m(passed out|fainted|unconscious|seizure)\M|\minfarto\M|\mheart attack\M'
      '|\m(duel\w+|dolor|presion|opresion|doi|dor|pain|hurts?|pressure)\M.{0,20}\m(pecho|peito|chest)\M|\m(pecho|peito|chest)\M.{0,12}\m(duel\w+|apriet\w+|doi|pain|hurts?)\M|\m(adormec|dorm|entumec)\w+\M.{0,25}\mbrazo\M')
    -- Lo que sigue también se pregunta antes de un tratamiento: "¿la extracción sangra mucho?" no es una emergencia, "¿por qué me sangra tanto?" sí.
    OR (NOT (p ~ '\?' AND t !~ '\m(me|mi|mis|le|nos|estoy|tengo|tiene|sangro|sangrando|ayer|hoy|hace|ayuda|i|my|he|she|meu|minha)\M') AND t ~ (
      -- Sangrado
      '\m(sangr|bleed)\w*\M.{0,40}\m(much\w+|demasiado|bastante|tanto|sin parar|sem parar|chorros|n(o|ao) (se )?(para|deja|detiene|corta|estanca)|horas|muito|demais|a lot|heavily|won''?t stop)\M|\mdesangr\w+|\mhemorragi\w*'
      '|\mn(o|ao) (me |se |le )?(para|deja|detiene|corta|estanca)\M.{0,15}\msangr?u?e?\w*|\m(much\w+|harta|llen[oa] de|perdiendo|escup\w+|muito) sang(re|ue)\M|\msangre\M.{0,10}\mno (se )?(para|detiene|corta)\M|\m(won''?t|can''?t|doesn''?t|not) stop (the )?bleeding\M'
      -- Hinchazón con fiebre
      '|\m(hinch|inch|inflam|flemon|absceso|swell|swollen)\w*\M.{0,60}\m(fiebre|febre|fever)\M|\m(fiebre|febre|fever)\M.{0,60}\m(hinch|inch|inflam|flemon|absceso|swell|swollen)\w*'
      -- Golpes
      '|\m(golpe\w*|accident\w*|atropell\w*|choque|choc\w+|cai|caida|pegaron|pelotazo|punetazo|patada|fell|hit|blow|knock\w*|punched|kicked|pancada|bati|bateu|(se cayo|caiu)(?! (la |el |mi |una? |a |o |um )?(resina|curacion|corona|puente|pieza|protesis|bracket|empaste|funda|diente|muela|restaur|obtur|coroa|dente)))\M.{0,60}\m(dientes?|muelas?|boca|cara|mandibula|labios?|tooth|teeth|mouth|face|jaw|dentes?|rosto)\M'
      '|\m(dientes?|muelas?|boca|cara|mandibula|labios?|dentes?|rosto)\M.{0,40}\m(golpe|accidente|caida|choque|pelotazo|punetazo|patada|acidente|queda)\M'))
  FROM (SELECT normalizar(p)) AS x(t);
$$;

-- ¿Parece escrito por otra máquina? Frases de contestador, o algo idéntico a lo que ya se le contestó.
CREATE OR REPLACE FUNCTION suena_automatico(p_contacto text, p_texto text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT t ~ '(mensaje|respuesta) automatic|en breve (le|les|te|lo|los|la|las|nos|un)\M|gracias por (comunicar|contactar|escribir|su mensaje|tu mensaje|preferir)|no responda a este|soy (el|la|un|una) (asistente|bot|chatbot)|(marque|digite|presione) (el |la |la opcion )?\d'
      OR (length(t) >= 15 AND EXISTS (
            SELECT 1 FROM mensajes m WHERE m.contacto_id = p_contacto AND m.direccion = 'entrada' AND m.turno IS NOT NULL
               AND m.creado_en > ahora() - interval '24 hours'
               AND regexp_replace(normalizar(m.texto), '[^a-z0-9]+', ' ', 'g') = regexp_replace(t, '[^a-z0-9]+', ' ', 'g')))
  FROM (SELECT normalizar(p_texto)) AS x(t);
$$;

-- Nadie lee y contesta tantas veces seguidas en menos de 4 segundos.
CREATE OR REPLACE FUNCTION contesta_como_maquina(p_contacto text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT count(*) >= 8 AND percentile_cont(0.5) WITHIN GROUP (ORDER BY x.tardo) < 4
  FROM (
    SELECT extract(epoch FROM min(m.creado_en) - (SELECT max(o.creado_en) FROM mensajes o
                                                   WHERE o.contacto_id = p_contacto AND o.direccion = 'salida' AND o.turno < m.turno)) AS tardo
    FROM mensajes m WHERE m.contacto_id = p_contacto AND m.direccion = 'entrada' AND m.turno IS NOT NULL
    GROUP BY m.turno ORDER BY m.turno DESC LIMIT 20
  ) x WHERE x.tardo IS NOT NULL;
$$;

-- El número del mensaje en su chat. Solo Telegram y el chat web los numeran en orden.
CREATE OR REPLACE FUNCTION numero_en_chat(p_externo text) RETURNS bigint LANGUAGE sql IMMUTABLE AS $$
  SELECT substring(p_externo FROM '^tg:[^:]+:(\d+)')::bigint;
$$;

-- De usted o de tú. "Su nombre quedó registrado" lo menciona, pero no lo pide.
CREATE OR REPLACE FUNCTION pide_el_nombre(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT coalesce(normalizar(p) ~ ('nombre y (el |su |tu )?apellido|nombre completo|a nombre de quien|\mcomo (te llamas|se llama (usted|quien|la persona))'
    || '|\m(su|tu) (nombre|apellido)\M(?! (ya |no )?(quedo|esta|aparece|figura|es)\M)'), false);
$$;

-- El paciente no aceptó, o pidió algo distinto a lo que se le propuso.
CREATE OR REPLACE FUNCTION no_acepta(p_texto text, p_accion text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p_accion = 'cancelar' AND t ~ '(cancel|anul)' THEN t ~ '\mno (\w+ ){0,2}(cancel|anul)'
    WHEN t ~ '\mno (confirmo|estoy de acuerdo|esta bien|quiero|puedo|me conviene)\M' THEN true
    WHEN t ~ '\m(pero|en vez|mejor (a|el|la|en|otro|otra|para|manana|no))\M' THEN true
    WHEN t ~ '\m(confirmo|confirmado|de acuerdo|esta bien|correcto|perfecto|sin problema|no hay problema|no tengo problema)\M' THEN false
    ELSE t ~ '^\W*(no|nop|negativo|todavia|aun|espere|espera|un momento)\M'
  END
  FROM (SELECT normalizar(p_texto)) AS x(t);
$$;

-- ¿Aceptó lo que se le propuso? Solo si alguna de sus frases, entera, dice que sí, y nada en el resto lo contradice.
-- Ante la duda, no: preguntar otra vez cuesta poco. Para que entienda otra forma de decirlo, se agrega la palabra a su lista.
CREATE OR REPLACE FUNCTION acepta(p_texto text, p_accion text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  WITH listas AS (
    SELECT
      string_to_array('si sip bien confirmo comfirmo confimo confirmar confirmado confirmada acepto aceptado aceptada acuerdo conforme correcto exacto supuesto parece'
        ' yes yep yeah sure correct confirm confirmed sim', ' ') AS un_si,
      -- También son muletillas: valen si el mensaje entero es eso.
      string_to_array('ya ok oki okis okey okay dale dele listo vale va bueno claro sale adelante genial excelente perfecto orale simon hagale great', ' ') AS muletilla,
      -- Acompañan sin decir que sí ni que no. Si la hora o el día son otros, lo ve corrige().
      string_to_array('por favor porfavor fabor porfabor porfa please gracias muchas mil muy amable thanks thank you obrigado obrigada hola buenas buenos dia dias tardes noches senor senora senorita doctor doctora'
        ' joven amigo amiga pues pe nomas ahora entonces que quiero deseo me de eso esa ese esta este la el lo mi su i it cita consulta turno reserva hora fecha cambio cancelacion para hijo hija mama papa esposo esposa hermano hermana'
        ' y a las del am pm media cuarto una dos tres cuatro cinco seis siete ocho nueve diez once doce lunes martes miercoles jueves viernes sabado'
        ' enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre', ' ') AS relleno,
      -- Pedir que se haga lo que está pendiente también es un sí: "agéndela", "cámbiela", "cancelar".
      '^(' || CASE p_accion WHEN 'cancelar' THEN 'cancel|anul' WHEN 'cambiar' THEN 'cambi|muev|mov|reprogram' ELSE 'agend|reserv|registr|separ|anot' END || ')(ar?|en?)?(me|nos|l[aeo]s?)*$' AS pedirlo,
      -- Dudar, posponer, arrepentirse o pedir otra cosa.
      '\m(no|nop|nope|nel|nunca|tampoco|pero|mejor|aunque|sino|luego|despues|mas (tarde|temprano|barato)|todavia|aun|esper\w+|pens\w+|piens\w+|consult(o|ar\w*)|una (consulta|pregunta|duda)|aviso|avisar\w*'
        '|creo|quizas?|tal ?vez|depende|prefier\w+|car[oa]s?|carisim[oa]|mal|otr[oa] (hora|dia|fecha|horario)|olvid\w+|dej\w+|arrepent\w+|not|don''t|but|later|maybe|nao|depois)\M|\msim,? mas\M'
        || CASE p_accion WHEN 'cancelar' THEN '|\m(cambi|muev|mover|reprogram)|\m(ir|voy|ire|asistir\w*|estare)\M' WHEN 'cambiar' THEN '|\m(cancel|anul)' ELSE '|\m(cancel|anul|cambi|muev|mover|reprogram)' END AS contradice
  ), mensaje AS (
    -- Se aparta lo que lleva un "no" que no niega, y se juntan las frases hechas.
    SELECT regexp_replace(regexp_replace(regexp_replace(regexp_replace(t,
             '\mno (hay|tengo|es) (ningun )?(problema|inconveniente)s?\M|\mno se preocupe\M|\mhasta luego\M'
               || CASE WHEN p_accion = 'cancelar' THEN '|\m(ya )?no (voy a |puedo |podre |pude |quiero |alcanzo a )?(poder )?(ir|asistir|llegar|venir)\M|\mya no (voy|puedo)\M' ELSE '' END, ' ', 'g'),
             '\m(asi es|como no|sin problemas?|sounds good|that works|pode (confirmar|ser)|((es|esta|todo|me parece) )+(muy )?(bien|correcto|perfecto|excelente|genial)' || CASE WHEN p_accion <> 'cancelar' THEN '|(ahi|alli) estare(mos)?' ELSE '' END || ')\M', 'bien', 'g'),
             '\mde una( vez)?\M', 'dale', 'g'),
             '([ap])\. ?m\M\.?', '\1m', 'g') AS t
    FROM (SELECT normalizar(regexp_replace(regexp_replace(coalesce(p_texto, ''), '[👍👌✅]', ' ok ', 'g'), '[👎❌🚫]', ' no ', 'g'))) AS x(t)
  ), frases AS (
    -- Una pregunta nunca es un sí: se aparta antes de mirar. "siii" vale como "si".
    SELECT bool_and(p = ANY (un_si || muletilla || relleno) OR p ~ pedirlo OR p ~ '^\d+$') AS entera, bool_or(p = ANY (un_si) OR p ~ pedirlo) AS dice_si, bool_or(p = ANY (muletilla)) AS asiente
    FROM listas, mensaje,
         regexp_split_to_table(regexp_replace(regexp_replace(t, '¿[^?]*\??', ';', 'g'), '[^.,;!\n?]*\?', ';', 'g'), '[.,;!¡\n]+') WITH ORDINALITY AS y(parte, n),
         regexp_split_to_table(btrim(regexp_replace(regexp_replace(parte, '[^a-z0-9]+', ' ', 'g'), '([aeiouky])\1+', '\1', 'g')), ' ') AS z(p)
    WHERE p <> '' GROUP BY n
  )
  SELECT coalesce(p_accion IN ('agendar', 'cambiar', 'cancelar') AND (SELECT t !~ contradice FROM mensaje, listas)
     AND (bool_or(entera AND dice_si) OR (bool_and(entera) AND bool_or(asiente) AND p_texto !~ '[¿?]')), false)
  FROM frases;
$$;

-- ¿Corrige en vez de confirmar? "*a las 5" o "el jueves" nombran otra hora u otro día que los del resumen.
CREATE OR REPLACE FUNCTION corrige(p_texto text, p_inicio timestamp) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  WITH oraciones AS (
    -- "sí, y otra a las 11 para Luz": lo que sigue es otra cita.
    SELECT o, n FROM regexp_split_to_table(regexp_replace(regexp_replace(normalizar(p_texto), '\my (otra|otro|ademas|tambien|para)\M.*$', ''),
                                                          '([ap])\.? ?m\M\.?', '\1m', 'g'), '[.!?¿\n]+') WITH ORDINALITY AS x(o, n)
  ), dicho AS (
    -- Si ya confirmó con todas sus letras, lo que diga en otra oración no cambia esta cita.
    SELECT string_agg(o, ' ' ORDER BY n) AS t FROM oraciones
    WHERE n <= coalesce((SELECT min(n) FROM oraciones WHERE o ~ '\m(confirmo|confirmado|de acuerdo|esta bien|correcto|perfecto)\M'), n)
  ), horas AS (
    SELECT coalesce(array_position(ARRAY['una','dos','tres','cuatro','cinco','seis','siete','ocho','nueve','diez','once','doce'], m[1]),
                    CASE WHEN m[1] ~ '^\d+$' THEN m[1]::int END) % 12 AS h,
           CASE m[3] WHEN 'media' THEN 30 WHEN 'cuarto' THEN 15 ELSE m[2]::int END AS min
    FROM dicho, regexp_matches(t, '\ma las? (una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce|\d{1,2})(?::(\d{2})| y (media|cuarto))?', 'g') AS m
    UNION ALL
    SELECT m[1]::int % 12, m[2]::int FROM dicho, regexp_matches(t, '\m(\d{1,2})(?::(\d{2}))? ?[ap]m\M', 'g') AS m
    UNION ALL
    SELECT m[1]::int % 12, m[2]::int FROM dicho, regexp_matches(t, '\m(\d{1,2}):(\d{2})\M', 'g') AS m
  ), dias AS (
    SELECT array_position(ARRAY['lunes','martes','miercoles','jueves','viernes','sabado','domingo'], m[1]) AS d
    FROM dicho, regexp_matches(t, '\m(lunes|martes|miercoles|jueves|viernes|sabado|domingo)\M', 'g') AS m
  ), fechas AS (
    SELECT m[1]::int AS f FROM dicho, regexp_matches(t, '\m(?:el|dia|lunes|martes|miercoles|jueves|viernes|sabado|domingo) (\d{1,2})\M(?!:| ?[ap]m)', 'g') AS m
  )
  SELECT coalesce((SELECT NOT bool_or(h = extract(hour FROM p_inicio)::int % 12 AND coalesce(min, extract(minute FROM p_inicio)::int) = extract(minute FROM p_inicio)::int) FROM horas), false)
      OR coalesce((SELECT NOT bool_or(d = extract(isodow FROM p_inicio)::int) FROM dias), false)
      OR coalesce((SELECT NOT bool_or(f = extract(day FROM p_inicio)::int) FROM fechas), false)
      -- "*Raúl" o "Raúl*" es la forma de corregir una palabra. "*Sí*" es solo negrita.
      OR (p_texto ~ '^\s*(\*[^*]+|[^*]+\*)\s*$' AND normalizar(p_texto) !~ '\m(si|ok|ya|dale|confirmo|confirmado|de acuerdo|esta bien|correcto|perfecto)\M');
$$;

-- ¿Alguna frase da por hecha una acción sobre una cita? Ignora preguntas, negaciones,
-- condiciones y frases sobre otra cosa ("su reclamo quedó registrado").
CREATE OR REPLACE FUNCTION da_por_hecho(p_texto text, p_participios text, p_verbos text)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT EXISTS (
    SELECT 1
    FROM regexp_split_to_table(regexp_replace(lower(coalesce(p_texto, '')), '([.!?:;])\s+', E'\\1\n', 'g'), '\n+') AS frase
    WHERE frase !~ '[¿?]'
      AND frase !~ '\m(no|aún|aun|todavía|todavia|sin|si|cuando|una vez|para que|antes de|hasta que|puede|podemos|puedo|podría|podria|desea|quiere|falta|debe)\M'
      AND frase !~ '\m(hora|horario|fecha|espacio)s?\M.{0,30}\m(est[aá]n?|qued[oó])\M'
      AND (frase ~ '\mcitas?\M' OR frase !~ '\m(aviso|mensaje|reclamo|consulta|pedido|recepci[oó]n)\M')
      AND (frase ~ ('\m(qued[oó]|queda|est[aá]|fue|ha sido|he|hemos|se ha)\M.{0,40}\m(' || p_participios || ')[oa]s?\M')
           OR frase ~ ('\m(' || p_verbos || ')\M'))
  );
$$;

-- Nombres internos que un paciente nunca debería ver.
-- ¿Le dice al paciente que recepción ya está avisada? "¿Quiere que avise?" o "le dejo un aviso" no cuentan.
CREATE OR REPLACE FUNCTION dice_que_aviso(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT t ~ '\m(avisé|comuniqué|informé|conté|pasé|dejé|dije|avisamos|avisado|comunicado|informado|notified|informed|told)\M[^.?!¿\n]{0,80}(recepción|reception|front desk)'
      OR t ~ 'recepción[^.?!¿\n]{0,15}\m(ya tiene|recibió|ya sabe|está al tanto|está avisada|fue avisada)\M'
  FROM (SELECT lower(p)) AS x(t)
  WHERE t !~ '\m(no|todavía no|aún no) (le |les |lo |la |he |hemos )?(avisé|comuniqué|informé|avisado|comunicado|informado)\M';
$$;

CREATE OR REPLACE FUNCTION muestra_lo_interno(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT p ~* '(horas_libres|preparar_(cita|cambio|cancelacion)|confirmar_solicitud|derivar_a_persona|mensaje_nuevo|"(ok|error|conversacion)"\s*:)';
$$;

-- ===========================================================================
-- Agenda
-- ===========================================================================

CREATE OR REPLACE FUNCTION bloques(p_fecha date) RETURNS TABLE (abre time, cierra time) LANGUAGE sql STABLE AS $$
  SELECT h.abre, h.cierra
  FROM horario h
  WHERE h.dia = extract(isodow FROM p_fecha)
    AND NOT EXISTS (SELECT 1 FROM dias_cerrados d WHERE d.fecha = p_fecha)
  ORDER BY h.abre;
$$;

-- El último día abierto antes de una fecha y el primero después.
CREATE OR REPLACE FUNCTION dias_cercanos(p_fecha date) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT string_agg(dia_texto(f), ' o ' ORDER BY f) FROM (
    (SELECT ahora()::date + n AS f FROM generate_series(0, p_fecha - ahora()::date - 1) AS n WHERE EXISTS (SELECT 1 FROM bloques(ahora()::date + n)) ORDER BY 1 DESC LIMIT 1)
    UNION ALL
    (SELECT p_fecha + n FROM generate_series(1, 14) AS n WHERE EXISTS (SELECT 1 FROM bloques(p_fecha + n)) ORDER BY 1 LIMIT 1)
  ) AS x;
$$;

CREATE OR REPLACE FUNCTION horario_texto(p_fecha date) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(
    (SELECT string_agg(to_char(b.abre, 'HH24:MI') || '-' || to_char(b.cierra, 'HH24:MI'), ' y ' ORDER BY b.abre)
       FROM bloques(p_fecha) b),
    'cerrado' || coalesce((SELECT ' (' || d.motivo || ')' FROM dias_cerrados d WHERE d.fecha = p_fecha), ''));
$$;

CREATE OR REPLACE FUNCTION atencion_texto() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(
    (SELECT 'La clínica está abierta en este momento y cierra a esta hora: ' || hora_texto(b.cierra)
       FROM bloques(ahora()::date) b
      WHERE ahora()::time >= b.abre AND ahora()::time < b.cierra),
    (SELECT 'La clínica está cerrada en este momento. Vuelve a abrir: ' || dia_texto(f.fecha) || ', ' || hora_texto(b.abre)
       FROM generate_series(0, 30) AS n
      CROSS JOIN LATERAL (SELECT ahora()::date + n AS fecha) f
      CROSS JOIN LATERAL bloques(f.fecha) b
      WHERE f.fecha + b.abre > ahora()::timestamp
      ORDER BY f.fecha, b.abre
      LIMIT 1),
    'La clínica está cerrada en este momento.');
$$;

-- Horas de inicio posibles. p_excluir ignora una cita: sirve para moverla.
CREATE OR REPLACE FUNCTION horas_disponibles(p_duracion integer, p_fecha date, p_excluir integer DEFAULT NULL)
RETURNS SETOF time LANGUAGE sql STABLE AS $$
  SELECT x.inicio::time
  FROM configuracion cfg
  CROSS JOIN LATERAL bloques(p_fecha) b
  CROSS JOIN LATERAL generate_series(
    p_fecha + b.abre,
    p_fecha + b.cierra - make_interval(mins => p_duracion),
    make_interval(mins => cfg.paso_minutos)) AS x(inicio)
  WHERE p_fecha <= ahora()::date + cfg.dias_maximos
    AND x.inicio::timestamptz >= ahora() + make_interval(mins => cfg.antelacion_minutos)
    AND NOT EXISTS (
      SELECT 1 FROM citas c
      WHERE c.estado = 'confirmada'
        AND c.id IS DISTINCT FROM p_excluir
        AND tstzrange(c.inicio, c.fin)
            && tstzrange(x.inicio::timestamptz, x.inicio::timestamptz + make_interval(mins => p_duracion)))
  ORDER BY x.inicio;
$$;

CREATE OR REPLACE FUNCTION horas_del_dia(p_duracion integer, p_fecha date, p_excluir integer DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT coalesce(jsonb_agg(to_char(h, 'HH24:MI') ORDER BY h), '[]')
  FROM horas_disponibles(p_duracion, p_fecha, p_excluir) AS h;
$$;

-- ["09:00","09:30","10:00","15:00"] -> "de 9:00 a. m. a 10:00 a. m. y 3:00 p. m.", como lo diría alguien de recepción.
CREATE OR REPLACE FUNCTION tramos_texto(p_horas jsonb) RETURNS text LANGUAGE sql STABLE AS $$
  WITH horas AS (
    SELECT t::time AS h, t::time - make_interval(mins => cfg.paso_minutos * (row_number() OVER (ORDER BY t))::int) AS tramo
    FROM configuracion cfg, jsonb_array_elements_text(p_horas) AS t
  ), partes AS (
    SELECT array_agg(x.texto ORDER BY x.desde) AS p FROM (
      SELECT min(h) AS desde, format('de %s a %s', hora_texto(min(h)), hora_texto(max(h))) AS texto FROM horas GROUP BY tramo HAVING count(*) > 2
      UNION ALL
      SELECT h, hora_texto(h) FROM horas WHERE tramo IN (SELECT tramo FROM horas GROUP BY tramo HAVING count(*) < 3)
    ) x
  )
  SELECT CASE cardinality(p) WHEN 1 THEN p[1] ELSE array_to_string(p[:cardinality(p) - 1], ', ') || ' y ' || p[cardinality(p)] END FROM partes;
$$;

CREATE OR REPLACE FUNCTION proximos_huecos(p_duracion integer, p_desde date, p_excluir integer DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('fecha', d.fecha, 'dia', dia_texto(d.fecha), 'libres', tramos_texto(d.horas)) ORDER BY d.fecha), '[]')
  FROM (
    SELECT f.fecha, h.horas
    FROM configuracion cfg
    CROSS JOIN LATERAL generate_series(0, cfg.dias_maximos::int) AS n
    CROSS JOIN LATERAL (SELECT ahora()::date + n AS fecha) f
    CROSS JOIN LATERAL (SELECT horas_del_dia(p_duracion, f.fecha, p_excluir) AS horas) h
    WHERE f.fecha >= p_desde AND h.horas <> '[]'
    ORDER BY f.fecha
    LIMIT 3
  ) d;
$$;

-- NULL si se puede agendar a esa hora. Si no, el motivo y las alternativas.
CREATE OR REPLACE FUNCTION revisar_hora(p_duracion integer, p_fecha date, p_hora time, p_excluir integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
  cfg      configuracion;
  v_inicio timestamptz := p_fecha + p_hora;
  v_libres jsonb;
  v_extra  jsonb;
BEGIN
  IF EXISTS (SELECT 1 FROM horas_disponibles(p_duracion, p_fecha, p_excluir) AS h WHERE h = p_hora) THEN
    RETURN NULL;
  END IF;

  SELECT * INTO STRICT cfg FROM configuracion;
  v_libres := horas_del_dia(p_duracion, p_fecha, p_excluir);
  v_extra := CASE
    WHEN v_libres <> '[]' THEN jsonb_build_object('dia', dia_texto(p_fecha), 'libres_ese_dia', tramos_texto(v_libres))
    ELSE jsonb_build_object('proximos_dias_con_espacio', proximos_huecos(p_duracion, p_fecha, p_excluir))
  END;

  RETURN CASE
    WHEN v_inicio <= ahora() THEN
      rechazo('ya_paso', 'Esa fecha y hora ya pasaron.', v_extra)
    WHEN p_fecha > ahora()::date + cfg.dias_maximos THEN
      rechazo('muy_lejos', format('Solo se agenda hasta el %s.', dia_texto(ahora()::date + cfg.dias_maximos)))
    WHEN NOT EXISTS (SELECT 1 FROM bloques(p_fecha)) THEN
      rechazo('cerrado', format('El %s la clínica no atiende: %s.', dia_texto(p_fecha), horario_texto(p_fecha)), v_extra)
    WHEN v_inicio < ahora() + make_interval(mins => cfg.antelacion_minutos) THEN
      rechazo('muy_pronto', format('Se agenda con al menos %s minutos de anticipación.', cfg.antelacion_minutos), v_extra)
    WHEN NOT EXISTS (SELECT 1 FROM bloques(p_fecha) b
                     WHERE p_hora >= b.abre AND p_fecha + p_hora + make_interval(mins => p_duracion) <= p_fecha + b.cierra) THEN
      rechazo('fuera_de_horario', format('Ese día se atiende %s y el servicio dura %s minutos.', horario_texto(p_fecha), p_duracion), v_extra)
    ELSE
      rechazo('no_disponible', 'Esa hora no está disponible.', v_extra)
  END;
END $$;

-- ===========================================================================
-- Piezas de las citas
-- ===========================================================================

CREATE OR REPLACE FUNCTION buscar_servicio(p text) RETURNS servicios LANGUAGE sql STABLE AS $$
  SELECT s FROM servicios s
  WHERE s.activo AND s.id = CASE WHEN p ~ '^\d{1,4}$' THEN p::int END;
$$;

-- La cita debe ser de quien escribe, estar confirmada y no haber empezado.
CREATE OR REPLACE FUNCTION buscar_cita(p_contacto text, p_cita text) RETURNS citas LANGUAGE sql STABLE AS $$
  SELECT c FROM citas c
  WHERE c.contacto_id = p_contacto AND c.estado = 'confirmada' AND c.inicio > ahora()
    AND c.id = CASE WHEN p_cita ~ '^\d{1,9}$' THEN p_cita::int END;
$$;

CREATE OR REPLACE FUNCTION cita_texto(c citas) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT format('n.º %s: %s, %s, a nombre de %s', c.id, s.nombre, momento_texto(c.inicio), c.paciente)
  FROM servicios s WHERE s.id = c.servicio_id;
$$;

CREATE OR REPLACE FUNCTION citas_vigentes(p_contacto text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT string_agg('- ' || cita_texto(c), E'\n' ORDER BY c.inicio)
  FROM citas c
  WHERE c.contacto_id = p_contacto AND c.estado = 'confirmada' AND c.inicio > ahora();
$$;

-- NULL si el nombre sirve. La IA a veces inventa uno: por eso debe aparecer en
-- lo que escribió el paciente o en una cita suya anterior.
CREATE OR REPLACE FUNCTION revisar_paciente(p_contacto text, p_paciente text) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_dicho text;
BEGIN
  IF p_paciente !~ '^[[:alpha:]][[:alpha:] .''-]{2,79}$' OR p_paciente !~ '\S\s+\S' THEN
    RETURN rechazo('falta_nombre', 'Hace falta el nombre y el apellido de la persona que se atenderá. Pídalos.');
  END IF;

  SELECT normalizar(coalesce(string_agg(t.texto, ' '), '')) INTO v_dicho
  FROM (
    SELECT m.texto FROM mensajes m WHERE m.contacto_id = p_contacto AND m.direccion = 'entrada'
    UNION ALL
    SELECT c.paciente FROM citas c WHERE c.contacto_id = p_contacto
  ) t;

  IF EXISTS (
    SELECT 1 FROM regexp_split_to_table(normalizar(p_paciente), '[^a-z]+') AS palabra
    WHERE length(palabra) >= 3 AND v_dicho !~ ('\m' || palabra || '\M')
  ) THEN
    RETURN rechazo('nombre_no_dicho', 'Ese nombre no aparece en lo que escribió el paciente. Úselo tal como lo escribió o pídalo.');
  END IF;
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION guardar_solicitud(
  p_quien contactos, p_accion text, p_cita integer, p_servicio smallint,
  p_paciente text, p_inicio timestamptz, p_resumen text
) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  DELETE FROM solicitudes WHERE contacto_id = p_quien.id;
  INSERT INTO solicitudes (contacto_id, accion, cita_id, servicio_id, paciente, inicio, resumen, turno, creada_en)
  VALUES (p_quien.id, p_accion, p_cita, p_servicio, p_paciente, p_inicio, p_resumen, p_quien.turno, ahora());
  RETURN jsonb_build_object(
    'ok', true,
    'estado', 'falta_confirmar',
    'resumen', p_resumen,
    'instruccion', 'Todavía no se registró nada. Muestre este resumen al paciente, pregúntele si confirma y espere su respuesta.');
END $$;

CREATE OR REPLACE FUNCTION solicitud_vigente(p_contacto text) RETURNS solicitudes LANGUAGE sql STABLE AS $$
  SELECT s FROM solicitudes s, configuracion cfg
  WHERE s.contacto_id = p_contacto
    AND s.creada_en > ahora() - make_interval(mins => cfg.minutos_para_confirmar);
$$;

-- Un aviso abierto por contacto: si insiste, se completa el que ya existe.
CREATE OR REPLACE FUNCTION avisar_a_recepcion(p_contacto text, p_motivo text, p_urgente boolean, p_origen text)
RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE
  v_motivo text := left(coalesce(nullif(limpiar_entrada(p_motivo), ''), 'Sin detalle'), 300);
BEGIN
  UPDATE derivaciones
     SET avisada_en = CASE WHEN p_urgente AND NOT urgente THEN NULL ELSE avisada_en END,  -- se agravó: avisar otra vez
         urgente = urgente OR p_urgente,
         motivo = CASE WHEN position(v_motivo IN motivo) > 0 THEN motivo ELSE left(motivo || ' | ' || v_motivo, 900) END
   WHERE contacto_id = p_contacto AND atendida_en IS NULL AND creada_en > ahora() - interval '12 hours';
  IF FOUND THEN RETURN false; END IF;
  INSERT INTO derivaciones (contacto_id, motivo, urgente, origen, creada_en)
  VALUES (p_contacto, v_motivo, p_urgente, p_origen, ahora());
  RETURN true;
END $$;

-- ===========================================================================
-- Lo que la IA puede usar (herramientas)
-- ===========================================================================

CREATE OR REPLACE FUNCTION horas_libres(p_servicio text, p_fecha text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg     configuracion;
  s       servicios := buscar_servicio(p_servicio);
  v_fecha date := leer_fecha(p_fecha);
  v_horas jsonb;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  IF s.id IS NULL THEN
    RETURN rechazo('servicio_invalido', 'Use el código numérico de la lista de servicios.');
  ELSIF s.requiere_evaluacion THEN
    RETURN rechazo('requiere_evaluacion', format('%s no se agenda directamente: primero va una evaluación dental. Ofrezca agendarla.', s.nombre));
  ELSIF v_fecha IS NULL THEN
    RETURN rechazo('fecha_invalida', 'Use el formato AAAA-MM-DD y una fecha que exista.');
  ELSIF v_fecha < ahora()::date THEN
    RETURN rechazo('ya_paso', format('Esa fecha ya pasó. Hoy es %s.', dia_texto(ahora()::date)));
  ELSIF v_fecha > ahora()::date + cfg.dias_maximos THEN
    RETURN rechazo('muy_lejos', format('Solo se agenda hasta el %s.', dia_texto(ahora()::date + cfg.dias_maximos)));
  END IF;

  v_horas := horas_del_dia(s.duracion_minutos, v_fecha);
  RETURN jsonb_build_object('ok', true, 'servicio', s.nombre, 'fecha', v_fecha, 'dia', dia_texto(v_fecha), 'horas', v_horas)
      || CASE WHEN v_horas <> '[]' THEN jsonb_build_object('mas_proxima', hora_texto((v_horas->>0)::time), 'libres', tramos_texto(v_horas), 'cada_minutos', cfg.paso_minutos)
              ELSE jsonb_build_object(
                'motivo', CASE WHEN EXISTS (SELECT 1 FROM bloques(v_fecha))
                               THEN 'Ese día ya no queda espacio.' ELSE 'Ese día la clínica no atiende: ' || horario_texto(v_fecha) || '.' END,
                'proximos_dias_con_espacio', proximos_huecos(s.duracion_minutos, v_fecha + 1)) END;
END $$;

CREATE OR REPLACE FUNCTION preparar_cita(p_contacto text, p_servicio text, p_fecha text, p_hora text, p_paciente text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg        configuracion;
  quien      contactos;
  s          servicios := buscar_servicio(p_servicio);
  v_fecha    date := leer_fecha(p_fecha);
  v_hora     time := leer_hora(p_hora);
  v_paciente text := btrim(regexp_replace(coalesce(p_paciente, ''), '\s+', ' ', 'g'));
  v_error    jsonb;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;

  IF s.id IS NULL THEN
    RETURN rechazo('servicio_invalido', 'Use el código numérico de la lista de servicios.');
  ELSIF s.requiere_evaluacion THEN
    RETURN rechazo('requiere_evaluacion', format('%s no se agenda directamente: primero va una evaluación dental. Ofrezca agendarla.', s.nombre));
  ELSIF v_fecha IS NULL OR v_hora IS NULL THEN
    RETURN rechazo('fecha_u_hora_invalida', 'Use fecha AAAA-MM-DD y hora HH:MM de 24 horas.');
  END IF;

  v_error := coalesce(revisar_hora(s.duracion_minutos, v_fecha, v_hora), revisar_paciente(quien.id, v_paciente));
  IF v_error IS NOT NULL THEN RETURN v_error; END IF;

  IF (SELECT count(*) FROM citas c WHERE c.contacto_id = quien.id AND c.estado = 'confirmada' AND c.inicio > ahora()) >= cfg.citas_por_contacto THEN
    RETURN rechazo('limite_de_citas', format('Este contacto ya tiene %s citas vigentes, que es el máximo por chat. Para más, lo ve recepción.', cfg.citas_por_contacto));
  END IF;

  RETURN guardar_solicitud(quien, 'agendar', NULL, s.id, v_paciente, v_fecha + v_hora,
    format('%s, %s, a nombre de %s, %s', s.nombre, momento_texto(v_fecha + v_hora), v_paciente, precio_texto(s)));
END $$;

CREATE OR REPLACE FUNCTION preparar_cambio(p_contacto text, p_cita text, p_fecha text, p_hora text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  quien   contactos;
  c       citas;
  s       servicios;
  v_fecha date := leer_fecha(p_fecha);
  v_hora  time := leer_hora(p_hora);
  v_error jsonb;
BEGIN
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  c := buscar_cita(quien.id, p_cita);
  IF c.id IS NULL THEN
    RETURN rechazo('cita_no_encontrada', 'Este paciente no tiene una cita vigente con ese número.',
      jsonb_build_object('citas_vigentes', coalesce(citas_vigentes(quien.id), 'ninguna')));
  ELSIF v_fecha IS NULL OR v_hora IS NULL THEN
    RETURN rechazo('fecha_u_hora_invalida', 'Use fecha AAAA-MM-DD y hora HH:MM de 24 horas.');
  ELSIF c.inicio = v_fecha + v_hora THEN
    RETURN rechazo('misma_hora', 'La cita ya está en esa fecha y hora.');
  END IF;

  SELECT * INTO STRICT s FROM servicios WHERE id = c.servicio_id;
  v_error := revisar_hora(s.duracion_minutos, v_fecha, v_hora, c.id);
  IF v_error IS NOT NULL THEN RETURN v_error; END IF;

  RETURN guardar_solicitud(quien, 'cambiar', c.id, s.id, c.paciente, v_fecha + v_hora,
    format('Cambiar la cita n.º %s (%s, a nombre de %s) del %s al %s', c.id, s.nombre, c.paciente,
           momento_texto(c.inicio), momento_texto(v_fecha + v_hora)));
END $$;

CREATE OR REPLACE FUNCTION preparar_cancelacion(p_contacto text, p_cita text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  quien contactos;
  c     citas;
BEGIN
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  c := buscar_cita(quien.id, p_cita);
  IF c.id IS NULL THEN
    RETURN rechazo('cita_no_encontrada', 'Este paciente no tiene una cita vigente con ese número.',
      jsonb_build_object('citas_vigentes', coalesce(citas_vigentes(quien.id), 'ninguna')));
  END IF;
  RETURN guardar_solicitud(quien, 'cancelar', c.id, c.servicio_id, c.paciente, c.inicio, 'Cancelar la cita ' || cita_texto(c));
END $$;

-- No recibe datos: ejecuta exactamente lo que el paciente vio en el resumen.
CREATE OR REPLACE FUNCTION confirmar_solicitud(p_contacto text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg     configuracion;
  quien   contactos;
  p       solicitudes;
  s       servicios;
  c       citas;
  previa  acciones;
  v_error jsonb;
  v_texto text;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  SELECT * INTO p FROM solicitudes WHERE contacto_id = quien.id;

  IF NOT FOUND THEN
    SELECT * INTO previa FROM acciones WHERE contacto_id = quien.id ORDER BY id DESC LIMIT 1;
    IF previa.turno = quien.turno THEN  -- repitió la llamada en el mismo turno: no se hace dos veces
      RETURN jsonb_build_object('ok', true, 'ya_estaba_hecho', true, 'cita', previa.cita_id, 'confirmacion', previa.confirmacion);
    END IF;
    RETURN rechazo('nada_pendiente', 'No hay nada por confirmar y no se hizo ningún cambio ahora. Si el paciente pidió otra cita, un cambio o una cancelación, prepárelo y muéstrele el resumen.');
  ELSIF p.creada_en <= ahora() - make_interval(mins => cfg.minutos_para_confirmar) THEN
    DELETE FROM solicitudes WHERE contacto_id = quien.id;
    RETURN rechazo('vencida', 'Pasó mucho tiempo desde el resumen. Revise otra vez las horas y prepárelo de nuevo.');
  ELSIF p.turno >= quien.turno THEN
    RETURN rechazo('espera_respuesta', 'El paciente aún no ha visto el resumen. Muéstrelo, pregunte si confirma y espere su respuesta.',
      jsonb_build_object('resumen', p.resumen));
  END IF;

  SELECT string_agg(m.texto, ' ' ORDER BY m.id) INTO v_texto
  FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'entrada' AND m.turno = quien.turno;
  IF NOT acepta(v_texto, p.accion) OR corrige(v_texto, p.inicio::timestamp) THEN
    RETURN rechazo('no_confirmo', 'El paciente no confirmó: atienda lo que dijo y, si corrigió la hora, el día o el nombre, prepárelo de nuevo. Si no quedó claro, pídale que conteste "sí" si está de acuerdo.',
      jsonb_build_object('resumen', p.resumen));
  END IF;

  SELECT * INTO s FROM servicios WHERE id = p.servicio_id;

  IF p.accion = 'agendar' THEN
    v_error := revisar_hora(s.duracion_minutos, p.inicio::date, p.inicio::time);
    IF v_error IS NULL THEN
      BEGIN
        INSERT INTO citas (contacto_id, servicio_id, paciente, inicio, fin, creada_en)
        VALUES (quien.id, s.id, p.paciente, p.inicio, p.inicio + make_interval(mins => s.duracion_minutos), ahora())
        RETURNING * INTO c;
      EXCEPTION WHEN exclusion_violation THEN  -- otra persona la tomó en este mismo instante
        v_error := coalesce(revisar_hora(s.duracion_minutos, p.inicio::date, p.inicio::time),
                            rechazo('no_disponible', 'Esa hora se acaba de ocupar.'));
      END;
    END IF;
  ELSE
    c := buscar_cita(quien.id, p.cita_id::text);
    IF c.id IS NULL THEN
      v_error := rechazo('cita_no_encontrada', 'Esa cita ya no está vigente.');
    ELSIF p.accion = 'cancelar' THEN
      UPDATE citas SET estado = 'cancelada', cambiada_en = ahora() WHERE id = c.id RETURNING * INTO c;
    ELSE
      v_error := revisar_hora(s.duracion_minutos, p.inicio::date, p.inicio::time, c.id);
      IF v_error IS NULL THEN
        BEGIN
          UPDATE citas SET inicio = p.inicio, fin = p.inicio + make_interval(mins => s.duracion_minutos), cambiada_en = ahora(), recordada_en = NULL, asistencia_en = NULL
           WHERE id = c.id RETURNING * INTO c;
        EXCEPTION WHEN exclusion_violation THEN
          v_error := coalesce(revisar_hora(s.duracion_minutos, p.inicio::date, p.inicio::time, c.id),
                              rechazo('no_disponible', 'Esa hora se acaba de ocupar.'));
        END;
      END IF;
    END IF;
  END IF;

  DELETE FROM solicitudes WHERE contacto_id = quien.id;
  IF v_error IS NOT NULL THEN RETURN v_error; END IF;

  v_texto := CASE p.accion
    WHEN 'cancelar' THEN format('Su cita n.º %s de %s, %s, quedó cancelada. Si desea otra fecha, la vemos por aquí.',
                                c.id, s.nombre, momento_texto(c.inicio))
    ELSE concat_ws(E'\n',
      CASE p.accion WHEN 'agendar' THEN 'Su cita quedó registrada.' ELSE 'Su cita quedó cambiada.' END,
      '',
      format('Cita n.º %s', c.id),
      s.nombre,
      initcap(split_part(momento_texto(c.inicio), ' ', 1)) || substr(momento_texto(c.inicio), length(split_part(momento_texto(c.inicio), ' ', 1)) + 1),
      'A nombre de ' || c.paciente,
      cfg.direccion,
      '',
      'Si necesita cambiarla o cancelarla, escríbame por aquí.')
  END;

  IF p.accion <> 'cancelar' THEN UPDATE contactos SET faltas = 0 WHERE id = quien.id; END IF;
  INSERT INTO acciones (contacto_id, turno, accion, cita_id, inicio, confirmacion, creada_en)
  VALUES (quien.id, quien.turno, p.accion, c.id, c.inicio, v_texto, ahora());

  RETURN jsonb_build_object('ok', true, 'cita', c.id, 'confirmacion', v_texto,
    'instruccion', 'Responda con el texto de "confirmacion" sin cambiarlo. Antes revise toda la conversación: si pidió otra cita que falta, llame ahora a preparar_cita y muestre ese resumen después de la confirmación; si hizo otra pregunta, contéstela al final.');
END $$;

CREATE OR REPLACE FUNCTION derivar_a_persona(p_contacto text, p_motivo text, p_urgente boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  v_nuevo    boolean := avisar_a_recepcion(p_contacto, p_motivo, coalesce(p_urgente, false), 'asistente');
  v_atencion text := atencion_texto();
BEGIN
  RETURN jsonb_build_object(
    'ok', true,
    'aviso', CASE WHEN v_nuevo THEN 'Recepción recibió el aviso.' ELSE 'Recepción ya tenía un aviso de este paciente; se agregó el detalle.' END,
    'atencion', v_atencion,
    'instruccion', 'Cuéntele con sus palabras que ya le avisó a recepción de lo que dijo. '
      || CASE WHEN p_urgente THEN 'No le hable del horario ni de citas.' WHEN v_atencion LIKE '%cerrada%' THEN 'Dígale cuándo abre.' ELSE 'No hace falta el horario.' END
      || ' No prometa una hora de respuesta.');
END $$;

-- ===========================================================================
-- Lo que usa el flujo de n8n alrededor de la IA. El recorrido completo está en docs/arquitectura.md
-- ===========================================================================

-- En cada conversación, el paciente se entera una vez de que habla con un asistente virtual.
CREATE OR REPLACE FUNCTION ya_se_presento(p_contacto text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM mensajes m JOIN contactos c ON c.id = m.contacto_id AND c.sesion = m.sesion
                  WHERE c.id = p_contacto AND m.direccion = 'salida' AND m.turno IS NOT NULL AND m.revision IS DISTINCT FROM 'espere');
$$;

-- El idioma en que escribe, si no es español. Con dudas, no dice nada.
CREATE OR REPLACE FUNCTION otro_idioma(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN t ~ '\m(el|los|las|una|que|para|quiero|quisiera|cuanto|cuesta|buenas|buenos|hola|gracias|cita|limpieza)\M' THEN NULL
    WHEN t ~ '\m(quanto|custa|obrigad[oa]|boa (noite|tarde)|bom dia|voces?|nao|preco|gostaria|limpeza|dentes|uma)\M' THEN 'portugués'
    WHEN t ~ '\m(how much|how|what|when|where|hello|please|thanks|thank you|appointment|cleaning|tooth|teeth|would|could|do you|are you|the|need)\M' THEN 'inglés' END
  FROM (SELECT normalizar(p)) AS x(t);
$$;

-- Lo más largo que se escucha: "un minuto", "90 segundos".
CREATE OR REPLACE FUNCTION tope_de_audio() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN segundos_audio = 60 THEN 'un minuto' WHEN segundos_audio % 60 = 0 THEN segundos_audio / 60 || ' minutos' ELSE segundos_audio || ' segundos' END FROM configuracion;
$$;

CREATE OR REPLACE FUNCTION contexto(p_contacto text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws(E'\n',
    '# Datos de la clínica',
    'Nombre: ' || cfg.negocio || CASE WHEN cfg.es_demo THEN ' (clínica ficticia: esto es una demostración)' ELSE '' END,
    'Dirección: ' || cfg.direccion || CASE WHEN cfg.es_demo THEN ' (dirección ficticia)' ELSE '' END,
    'Servicios (código. nombre: detalle | duración | precio):',
    (SELECT string_agg(format('%s. %s: %s | %s min | %s%s', s.id, s.nombre, s.descripcion, s.duracion_minutos, precio_texto(s),
                              CASE WHEN s.requiere_evaluacion THEN ' | no se agenda por chat sin evaluación previa' ELSE '' END), E'\n' ORDER BY s.id)
       FROM servicios s WHERE s.activo),
    'Horario de atención:',
    (SELECT string_agg(format('%s: %s', (ARRAY['lunes','martes','miércoles','jueves','viernes','sábado','domingo'])[d],
                              coalesce((SELECT string_agg(to_char(h.abre, 'HH24:MI') || '-' || to_char(h.cierra, 'HH24:MI'), ' y ' ORDER BY h.abre)
                                          FROM horario h WHERE h.dia = d), 'cerrado')), E'\n' ORDER BY d)
       FROM generate_series(1, 7) AS d),
    format('Se agenda con al menos %s minutos de anticipación y hasta %s días adelante.', cfg.antelacion_minutos, cfg.dias_maximos),
    (SELECT string_agg(i.tema || ': ' || i.contenido, E'\n' ORDER BY i.tema) FROM informacion i),
    'Notas de voz: ' || CASE WHEN cfg.audios_por_dia > 0 AND p_contacto LIKE 'telegram:%' OR p_contacto LIKE 'prueba:%' THEN 'puede mandarlas, de hasta ' || tope_de_audio() || '.'
                             ELSE 'por este chat no se pueden escuchar.' END,
    '',
    '# Estado en este momento',
    format('Ahora es %s de %s, %s %s', dia_texto(ahora()::date), extract(year FROM ahora())::int, hora_texto(ahora()::time), atencion_texto()),
    'Calendario para convertir en fecha lo que diga el paciente:',
    (SELECT string_agg(format('%s = %s%s%s', ahora()::date + n, dia_texto(ahora()::date + n), CASE n WHEN 0 THEN ' (hoy)' WHEN 1 THEN ' (mañana)' ELSE '' END,
                              CASE WHEN EXISTS (SELECT 1 FROM bloques(ahora()::date + n)) THEN ''
                                   ELSE ', cerrado' || coalesce((SELECT ' por ' || dc.motivo FROM dias_cerrados dc WHERE dc.fecha = ahora()::date + n), '')
                                     || '. Ofrece ' || dias_cercanos(ahora()::date + n) END), E'\n' ORDER BY n)
       FROM generate_series(0, 14) AS n),
    (SELECT 'Otros días cerrados: ' || string_agg(format('%s (%s)', dia_texto(dc.fecha), dc.motivo), ', ' ORDER BY dc.fecha)
       FROM dias_cerrados dc WHERE dc.fecha BETWEEN ahora()::date + 15 AND ahora()::date + cfg.dias_maximos),
    'Citas vigentes de este paciente:',
    coalesce(citas_vigentes(p_contacto), 'ninguna'),
    'Pendiente de que el paciente confirme:',
    coalesce((SELECT con_punto(p.resumen) || ' Si acepta, llama a confirmar_solicitud.' FROM solicitud_vigente(p_contacto) p WHERE p.resumen IS NOT NULL), 'nada'),
    (SELECT format('Ya se salió del tema %s %s. Si vuelve a hacerlo, dilo en una sola frase corta, sin preguntas y distinta a la anterior.', c.desvios, CASE c.desvios WHEN 1 THEN 'vez' ELSE 'veces' END)
       FROM contactos c WHERE c.id = p_contacto AND c.desvios > 0),
    CASE WHEN ya_se_presento(p_contacto) THEN 'Ya se saludaron: no saludes ni te presentes otra vez, ve directo a la respuesta.'
         ELSE format('Es su primer mensaje. Empieza así: "%s, soy el asistente virtual de %s%s." Deja una línea en blanco y sigue con tu respuesta, sin otro saludo. Si te escribe en otro idioma, traduce también esa frase. Si es una emergencia, no saludes.',
                     saludo(), cfg.negocio, CASE WHEN cfg.es_demo THEN ' (demostración)' ELSE '' END) END)
  FROM configuracion cfg;
$$;

-- En qué silencio está la persona. 'ignorado' y 'firme' no se levantan escribiendo; 'pausa' (por ráfaga) y 'visto', sí.
CREATE OR REPLACE FUNCTION silencio(c contactos) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN c.ignorado_hasta > ahora() THEN 'ignorado'
              WHEN c.pausado_hasta > ahora() THEN CASE c.pausa_motivo WHEN 'rafaga' THEN 'pausa' ELSE 'firme' END
              WHEN c.en_visto_hasta > ahora() THEN 'visto' END;
$$;

-- Vuelve en serio: se le atiende, también por lo que escribió mientras tanto si era de la clínica.
CREATE OR REPLACE FUNCTION levantar_silencio(p_contacto text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c contactos;
BEGIN
  SELECT * INTO STRICT c FROM contactos WHERE id = p_contacto;
  UPDATE mensajes m SET estado = 'pendiente', revision = NULL
   WHERE m.contacto_id = c.id AND m.direccion = 'entrada' AND m.turno IS NULL AND m.revision IN ('pausa', 'visto')
     AND m.creado_en >= c.silencio_desde AND habla_del_negocio(m.texto) AND NOT suena_automatico(c.id, m.texto);
  UPDATE contactos SET pausado_hasta = NULL, pausa_motivo = NULL, en_visto_hasta = NULL, silencio_desde = NULL, consultas_vuelta = 0,
         volvio_en = CASE WHEN c.pausado_hasta > ahora() THEN ahora() ELSE volvio_en END,
         desvios = CASE WHEN c.en_visto_hasta > ahora() THEN (SELECT desvios_maximos - 1 FROM configuracion) ELSE desvios END
   WHERE id = c.id;
END $$;

-- Una señal más de que solo está para molestar. Al juntar varias, se le ignora por completo.
CREATE OR REPLACE FUNCTION sumar_falta(p_contacto text) RETURNS void LANGUAGE sql AS $$
  UPDATE contactos c SET faltas = least(c.faltas + 1, 1000),
         ignorado_hasta = CASE WHEN c.faltas + 1 >= cfg.faltas_maximas THEN ahora() + make_interval(hours => cfg.horas_ignorado) ELSE c.ignorado_hasta END
  FROM configuracion cfg WHERE c.id = p_contacto;
$$;

CREATE OR REPLACE FUNCTION aviso_de_audio(p_motivo text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT CASE p_motivo
    WHEN 'audio_largo'   THEN 'Ese audio es muy largo: puedo escuchar hasta ' || tope_de_audio() || '. ¿Me lo manda más corto o me lo escribe, por favor?'
    WHEN 'audios_dia'    THEN 'Por hoy ya no puedo escuchar más audios. ¿Me lo escribe, por favor?'
    WHEN 'audio_confuso' THEN 'No se entiende bien el audio. ¿Me lo repite o me lo escribe, por favor?'
    ELSE 'No pude escuchar su audio. ¿Me lo escribe, por favor?' END;
$$;

-- Toma una nota de voz para pasarla a texto. Mientras dure el plazo nadie más la toma: así no se paga dos veces.
CREATE OR REPLACE FUNCTION escuchar(p_mensaje bigint) RETURNS jsonb LANGUAGE sql AS $$
  UPDATE mensajes m SET estado = 'escuchando', listo_en = ahora() + interval '90 seconds'
    FROM configuracion cfg WHERE m.id = p_mensaje
  RETURNING jsonb_build_object('accion', 'escuchar', 'contacto', m.contacto_id, 'mensaje_id', m.id, 'archivo', m.audio->>'archivo', 'maximo', cfg.segundos_audio);
$$;

-- Ni en silencio ni sin cupo se deja sola a una persona en peligro. Va sin la IA: así una máquina no puede abusar.
CREATE OR REPLACE FUNCTION responder_emergencia(p_contacto text, p_sesion integer, p_texto text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_aviso text;
  v_id    bigint;
BEGIN
  PERFORM avisar_a_recepcion(p_contacto, 'Posible emergencia: ' || p_texto, true, 'sistema');
  IF EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = p_contacto AND m.direccion = 'salida'
                AND m.revision = 'emergencia' AND m.creado_en > ahora() - interval '10 minutes') THEN
    RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'emergencia');
  END IF;
  SELECT CASE WHEN quiere_morir(p_texto)
    THEN 'Siento mucho que esté pasando por esto. Soy un asistente virtual y no puedo acompañarle como merece. En ' || cfg.linea_de_ayuda || ', le escuchan gratis las 24 horas. Por favor, no se quede solo.'
    ELSE 'Si es una emergencia, vaya ya a emergencias del hospital más cercano. Ya le avisé a recepción.' END
    INTO STRICT v_aviso FROM configuracion cfg;
  INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, creado_en)
  VALUES (p_contacto, 'salida', v_aviso, 'enviado', p_sesion, 'emergencia', ahora())
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('accion', 'avisar', 'motivo', 'emergencia', 'aviso', v_aviso, 'salida_id', v_id);
END $$;

-- Primer filtro. Devuelve qué hacer con el mensaje: atender, escuchar, avisar o ignorar.
-- p_audio trae el archivo y los segundos, si es una nota de voz que se puede pasar a texto.
CREATE OR REPLACE FUNCTION recibir_mensaje(
  p_contacto text, p_nombre text, p_externo_id text, p_tipo text, p_texto text, p_audio jsonb DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg       configuracion;
  quien     contactos;
  v_texto   text := limpiar_entrada(p_texto);
  v_tipo    text := lower(coalesce(nullif(p_tipo, ''), 'text'));
  v_id      bigint;
  v_sesion  integer;
  v_dia     integer;
  v_total   integer;
  v_respuestas integer;
  v_suyos   integer;
  v_todos   integer;
  v_iguales integer;
  v_turnos  integer;
  v_silencio text;
  v_firme   boolean;
  v_emergencia boolean;
  v_sin_cupo boolean;
  v_dudoso  boolean := false;
  v_espera  numeric;
  v_pausa   text;
  v_motivo  text;
  v_aviso   text;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;

  INSERT INTO contactos (id, nombre, creado_en) VALUES (p_contacto, limpiar_nombre(p_nombre), ahora())
  ON CONFLICT (id) DO UPDATE SET nombre = coalesce(excluded.nombre, contactos.nombre);
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;

  v_sesion := quien.sesion + CASE
    WHEN quien.ultimo_mensaje_en < ahora() - make_interval(hours => cfg.horas_sesion) THEN 1 ELSE 0 END;

  INSERT INTO mensajes (contacto_id, externo_id, direccion, tipo, texto, estado, sesion, creado_en)
  VALUES (quien.id, nullif(p_externo_id, ''), 'entrada', v_tipo, v_texto, 'descartado', v_sesion, ahora())
  ON CONFLICT (externo_id) DO NOTHING
  RETURNING id INTO v_id;
  IF v_id IS NULL THEN  -- el canal entregó el mismo mensaje otra vez
    SELECT m.id INTO v_id FROM mensajes m WHERE m.externo_id = p_externo_id AND m.estado = 'escuchando' AND m.listo_en < ahora();
    IF v_id IS NOT NULL THEN RETURN escuchar(v_id); END IF;  -- se cortó mientras la escuchaba
    RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'repetido');
  END IF;

  UPDATE contactos SET sesion = v_sesion, ultimo_mensaje_en = ahora() WHERE id = quien.id;

  -- ¿Está hablando con otra máquina, o alguien está abusando?
  SELECT count(*) INTO v_dia
    FROM mensajes m
   WHERE m.contacto_id = quien.id AND m.direccion = 'entrada' AND m.creado_en > ahora() - interval '24 hours';

  SELECT count(*) INTO v_total  -- solo respuestas de la IA: lo ignorado no gasta el cupo común
    FROM mensajes m
   WHERE m.direccion = 'salida' AND m.turno IS NOT NULL AND m.creado_en > ahora() - interval '24 hours' AND m.contacto_id NOT LIKE 'prueba:%';

  SELECT count(*) INTO v_respuestas  -- las que costaron: las de la IA
    FROM mensajes m
   WHERE m.contacto_id = quien.id AND m.direccion = 'salida' AND m.turno IS NOT NULL AND m.creado_en > ahora() - interval '24 hours';

  SELECT count(*) INTO v_iguales
    FROM (SELECT m.texto FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'entrada'
             AND m.creado_en >= coalesce(quien.reiniciado_en, '-infinity')
           ORDER BY m.id DESC LIMIT cfg.textos_iguales) u
   WHERE length(v_texto) >= 25 AND normalizar(u.texto) = normalizar(v_texto);

  -- La ráfaga cuenta turnos: varios mensajes seguidos antes de una respuesta valen uno.
  SELECT count(DISTINCT m.turno) INTO v_turnos
    FROM mensajes m
   WHERE m.contacto_id = quien.id AND m.direccion = 'entrada'
     AND m.creado_en > greatest(ahora() - make_interval(mins => cfg.minutos_rafaga), quien.volvio_en, quien.reiniciado_en);

  v_emergencia := es_emergencia(v_texto);
  v_sin_cupo := quien.id NOT LIKE 'prueba:%' AND (v_total >= cfg.mensajes_por_dia_total OR v_respuestas >= cfg.respuestas_por_dia);
  v_silencio := silencio(quien);
  IF v_dia > cfg.mensajes_por_dia AND NOT coalesce(quien.pausado_hasta > ahora() AND quien.pausa_motivo = 'dia', false) THEN
    v_pausa := 'dia'; v_motivo := format('Pausa automática: más de %s mensajes en un día.', cfg.mensajes_por_dia);
  ELSIF v_iguales >= cfg.textos_iguales AND v_silencio IS DISTINCT FROM 'firme' THEN
    v_pausa := 'repite'; v_motivo := format('Pausa automática: repitió %s veces el mismo texto; puede ser una respuesta automática.', cfg.textos_iguales);
  ELSIF v_silencio IS NULL AND v_turnos >= cfg.turnos_por_rafaga THEN
    v_firme := contesta_como_maquina(quien.id) OR coalesce(quien.volvio_en > ahora() - interval '24 hours', false);
    IF NOT v_firme AND (v_emergencia OR (habla_del_negocio(v_texto) AND NOT suena_automatico(quien.id, v_texto))) THEN
      UPDATE contactos SET volvio_en = ahora() WHERE id = quien.id;  -- es largo, pero va en serio: no hay por qué cortarlo
    ELSE
      v_pausa := CASE WHEN v_firme THEN 'bot' ELSE 'rafaga' END;
      v_motivo := format('Pausa automática: más de %s respuestas en %s minutos.', cfg.turnos_por_rafaga, cfg.minutos_rafaga);
    END IF;
  END IF;

  IF v_pausa IS NOT NULL THEN
    UPDATE contactos SET pausado_hasta = ahora() + CASE v_pausa WHEN 'dia' THEN interval '24 hours' ELSE make_interval(mins => cfg.minutos_pausa) END,
           pausa_motivo = v_pausa, silencio_desde = ahora(), consultas_vuelta = 0 WHERE id = quien.id;
    UPDATE mensajes SET estado = 'descartado', revision = 'pausa' WHERE contacto_id = quien.id AND direccion = 'entrada' AND (id = v_id OR estado = 'pendiente');
    IF v_pausa <> 'rafaga' THEN PERFORM avisar_a_recepcion(quien.id, v_motivo, false, 'sistema'); END IF;
    IF NOT v_emergencia THEN
      IF v_silencio IS NOT NULL THEN RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'en_pausa'); END IF;  -- ya se le había avisado
      v_aviso := CASE v_pausa
        WHEN 'rafaga' THEN 'Me están llegando muchos mensajes seguidos, así que voy a parar un rato. Si necesita una cita o tiene una consulta de la clínica, dígamelo y seguimos.'
        ELSE 'Me llegaron muchos mensajes seguidos y voy a parar un rato. Ya le avisé a recepción para que le escriba una persona.' END;
      v_motivo := 'pausa';
    END IF;
  END IF;

  -- Regla única: una emergencia se atiende antes que cualquier límite, pausa o filtro.
  IF v_emergencia THEN
    IF v_pausa IS NULL AND v_silencio IN ('pausa', 'visto') AND NOT v_sin_cupo AND v_tipo = 'text' THEN
      PERFORM levantar_silencio(quien.id);
    END IF;
    IF v_pausa IS NOT NULL OR v_silencio IN ('firme', 'ignorado') OR v_sin_cupo OR v_tipo <> 'text' THEN
      RETURN responder_emergencia(quien.id, v_sesion, v_texto);
    END IF;

  ELSIF v_pausa IS NOT NULL THEN
    NULL;  -- ya quedó armado el aviso de pausa

  ELSIF v_silencio IS NOT NULL THEN
    IF v_silencio IN ('pausa', 'visto') AND v_tipo = 'text' AND v_texto <> '' AND NOT suena_automatico(quien.id, v_texto)
       AND (quien.id LIKE 'prueba:%' OR (v_respuestas < cfg.respuestas_por_dia AND v_total < cfg.mensajes_por_dia_total)) THEN
      IF habla_del_negocio(v_texto) THEN
        PERFORM levantar_silencio(quien.id);
      ELSIF quien.consultas_vuelta < cfg.consultas_por_pausa THEN
        v_dudoso := true;  -- lo decide una consulta corta a la IA, cuando termine de escribir
      END IF;
    END IF;
    IF NOT v_dudoso AND silencio((SELECT c FROM contactos c WHERE c.id = quien.id)) IS NOT NULL THEN
      UPDATE mensajes SET revision = CASE v_silencio WHEN 'ignorado' THEN 'ignorado' ELSE 'visto' END WHERE id = v_id;
      RETURN jsonb_build_object('accion', 'ignorar', 'motivo', CASE v_silencio WHEN 'pausa' THEN 'en_pausa' WHEN 'firme' THEN 'en_pausa' ELSE v_silencio END);
    END IF;

  ELSIF v_texto ~* '(https?://|www\.|bit\.ly/)' AND NOT habla_del_negocio(v_texto) THEN
    RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'publicidad');
  END IF;

  IF v_emergencia OR v_aviso IS NOT NULL OR v_dudoso THEN
    NULL;  -- ya está decidido
  ELSIF v_total >= cfg.mensajes_por_dia_total AND quien.id NOT LIKE 'prueba:%' THEN
    IF EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.revision = 'cupo' AND m.creado_en > ahora() - interval '12 hours') THEN
      RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'cupo');
    END IF;
    v_aviso := 'Hoy ya no puedo responder más mensajes. Escríbame mañana, por favor. Si es una emergencia, vaya al hospital más cercano. Si está pasando por un momento difícil, en ' || cfg.linea_de_ayuda || ', le escuchan gratis las 24 horas.';
    v_motivo := 'cupo';
  ELSIF v_respuestas >= cfg.respuestas_por_dia AND quien.id NOT LIKE 'prueba:%' THEN
    IF EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.revision = 'tope' AND m.creado_en > ahora() - interval '24 hours') THEN
      RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'tope');
    END IF;
    v_aviso := 'Por hoy ya conversamos bastante y no voy a poder seguir respondiéndole. Mañana con gusto continuamos. Si es una emergencia, vaya al hospital más cercano. Si está pasando por un momento difícil, en ' || cfg.linea_de_ayuda || ', le escuchan gratis las 24 horas.';
    v_motivo := 'tope';
  ELSIF v_tipo IN ('audio', 'voice', 'image', 'video', 'document', 'location', 'contacts') THEN
    v_motivo := 'solo_texto';
    IF p_audio IS NOT NULL AND (cfg.audios_por_dia > 0 OR quien.id LIKE 'prueba:%') THEN
      -- Escucharla cuesta: primero los límites. Las del chat de prueba ya vienen en texto.
      SELECT count(*) FILTER (WHERE m.contacto_id = quien.id), count(*) FILTER (WHERE m.contacto_id NOT LIKE 'prueba:%') INTO v_suyos, v_todos
        FROM mensajes m WHERE m.direccion = 'entrada' AND m.audio IS NOT NULL AND m.creado_en > ahora() - interval '24 hours';
      IF (p_audio->>'segundos')::numeric > cfg.segundos_audio THEN
        v_motivo := 'audio_largo';
      ELSIF quien.id NOT LIKE 'prueba:%' AND (v_suyos >= cfg.audios_por_dia OR v_todos >= cfg.audios_por_dia_total) THEN
        v_motivo := 'audios_dia';
      ELSE
        UPDATE mensajes SET audio = p_audio WHERE id = v_id;
        RETURN escuchar(v_id);
      END IF;
    END IF;
    -- Si manda cinco fotos seguidas, basta con avisar una vez.
    IF EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.revision = v_motivo
                AND m.creado_en > ahora() - CASE v_motivo WHEN 'audio_largo' THEN interval '1 minute' ELSE interval '5 minutes' END) THEN
      RETURN jsonb_build_object('accion', 'ignorar', 'motivo', v_motivo);
    END IF;
    v_aviso := CASE
      WHEN v_motivo <> 'solo_texto' THEN aviso_de_audio(v_motivo)
      WHEN v_tipo IN ('audio', 'voice') AND cfg.audios_por_dia > 0 AND quien.id LIKE 'telegram:%' THEN 'Ese archivo no lo puedo escuchar, solo notas de voz. ¿Me lo graba o me lo escribe, por favor?'
      WHEN v_tipo IN ('audio', 'voice') THEN 'No puedo escuchar audios por aquí. ¿Me lo escribe, por favor?'
      WHEN v_tipo = 'image' THEN 'No puedo ver fotos por aquí. Cuénteme qué le pasa y, si hace falta, le busco una evaluación para que lo revisen.'
      WHEN v_tipo IN ('video', 'document') THEN 'No puedo abrir archivos por aquí. Si es sobre su tratamiento, tráigalo el día de su cita.'
      ELSE 'Solo puedo leer mensajes de texto. ¿Me lo escribe, por favor?' END;
  ELSIF v_tipo <> 'text' OR v_texto = '' THEN  -- reacciones, avisos del sistema
    RETURN jsonb_build_object('accion', 'ignorar', 'motivo', 'sin_texto');
  END IF;

  IF v_aviso IS NOT NULL THEN
    INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, creado_en)
    VALUES (quien.id, 'salida', v_aviso, 'enviado', v_sesion, v_motivo, ahora())
    RETURNING id INTO v_id;
    RETURN jsonb_build_object('accion', 'avisar', 'motivo', v_motivo, 'aviso', v_aviso, 'salida_id', v_id);
  END IF;

  UPDATE mensajes SET estado = 'pendiente' WHERE id = v_id;
  v_espera := segundos_de_espera(quien.id, v_texto);
  UPDATE mensajes SET listo_en = ahora() + make_interval(secs => v_espera::double precision) WHERE id = v_id;
  RETURN jsonb_build_object('accion', 'atender', 'mensaje_id', v_id, 'espera', v_espera, 'callado', v_dudoso OR es_cortesia(v_texto));
END $$;

-- Una sola respuesta en curso por paciente. Devuelve NULL si no toca responder.
CREATE OR REPLACE FUNCTION tomar_turno(p_contacto text, p_mensaje_id bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg         configuracion;
  quien       contactos;
  v_texto     text;
  v_historial jsonb;
  v_ultima    text;
  v_anterior  text;
  v_demora    interval;
  v_rapida    text;
  v_id        bigint;
  v_gestos    boolean;
  v_adorno    jsonb;
  v_preguntas integer;
  v_cruce     boolean;
  v_msj       mensajes;
  v_recordado boolean;
  c           citas;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  SELECT * INTO quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  IF NOT FOUND OR silencio(quien) IN ('ignorado', 'firme') OR quien.ocupado_hasta > ahora() THEN
    RETURN NULL;  -- quien está respondiendo tomará este mensaje al terminar
  END IF;
  IF EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente' AND m.id > p_mensaje_id) THEN
    RETURN NULL;  -- siguió escribiendo: responde la ejecución del último mensaje
  END IF;
  IF EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'escuchando' AND m.listo_en > ahora()) THEN
    RETURN NULL;  -- falta oír una nota de voz: quien la escucha contesta todo junto
  END IF;
  -- El turno anterior se cortó sin responder (se apagó la computadora): se retoma lo que quedó.
  IF quien.ocupado_hasta IS NOT NULL THEN
    UPDATE mensajes SET estado = 'pendiente' WHERE contacto_id = quien.id AND direccion = 'entrada' AND turno = quien.turno;
  END IF;

  SELECT string_agg(coalesce('(responde a "' || m.responde_a || '") ', '') || m.texto, E'\n' ORDER BY m.id), ahora() - min(m.enviado_en)
    INTO v_texto, v_demora
  FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente';
  IF v_texto IS NULL THEN RETURN NULL; END IF;

  -- Está en pausa o en visto y no es claro si vuelve en serio: lo decide una consulta corta a la IA.
  IF silencio(quien) IS NOT NULL THEN
    SELECT max(m.id) INTO v_id FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente';
    IF quien.consultas_vuelta >= cfg.consultas_por_pausa THEN
      UPDATE mensajes SET estado = 'descartado', revision = 'visto' WHERE contacto_id = quien.id AND estado = 'pendiente';
      RETURN NULL;
    END IF;
    UPDATE contactos SET consultas_vuelta = consultas_vuelta + 1 WHERE id = quien.id;
    RETURN jsonb_build_object('contacto', quien.id, 'hasta', v_id, 'consulta', jsonb_build_object(
      'conversacion', (SELECT coalesce(jsonb_agg(jsonb_build_object('de', CASE u.direccion WHEN 'entrada' THEN 'paciente' ELSE 'asistente' END, 'texto', left(u.texto, 300)) ORDER BY u.id), '[]')
                         FROM (SELECT * FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado <> 'pendiente' ORDER BY m.id DESC LIMIT 8) u),
      'mensaje_nuevo', left(v_texto, 1000))::text);
  END IF;
  v_texto := right(v_texto, 3000);  -- cien mensajes de golpe tampoco pueden salir caros

  -- A un "sí" al recordatorio, o a un "ahí estaré" en cualquier momento, se le contesta con su cita y sin la IA.
  v_recordado := 'recordatorio' = (SELECT m.revision FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida' ORDER BY m.id DESC LIMIT 1);
  IF length(v_texto) < 40 AND v_texto !~ '\?' AND NOT no_acepta(v_texto, 'agendar')
     AND (v_recordado AND normalizar(v_texto) ~ '^\W*(si|sip|claro|ok|okey|ya|listo|dale|confirmo|por supuesto|de acuerdo|perfecto|ahi estare)\M'
          OR normalizar(v_texto) ~ '\m(ahi|alli) (estare|estaremos)\M' AND (solicitud_vigente(quien.id)).contacto_id IS NULL) THEN
    SELECT * INTO c FROM citas x WHERE x.contacto_id = quien.id AND x.estado = 'confirmada' AND x.inicio > ahora() AND (x.recordada_en IS NOT NULL OR NOT coalesce(v_recordado, false))
     ORDER BY x.recordada_en DESC NULLS LAST, coalesce(x.cambiada_en, x.creada_en) DESC, x.inicio LIMIT 1;
    IF c.id IS NOT NULL AND NOT corrige(v_texto, c.inicio::timestamp) THEN
      IF v_recordado THEN UPDATE citas SET asistencia_en = ahora() WHERE id = c.id; END IF;  -- respondió si vendrá: queda en la agenda
      v_rapida := format('Perfecto, le esperamos %s a las %s.', CASE c.inicio::date - ahora()::date WHEN 0 THEN 'hoy' WHEN 1 THEN 'mañana' ELSE 'el ' || dia_texto(c.inicio::date) END,
                         rtrim(hora_texto(c.inicio::time), '.'));
      UPDATE mensajes SET estado = 'atendido', revision = 'asistencia' WHERE contacto_id = quien.id AND estado = 'pendiente';
      INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, creado_en)
      VALUES (quien.id, 'salida', v_rapida, 'enviado', quien.sesion, 'asistencia', ahora()) RETURNING id INTO v_id;
      RETURN jsonb_build_object('contacto', quien.id, 'respuesta', v_rapida, 'salida_id', v_id);
    END IF;
  END IF;

  -- "gracias", "ok", "jaja"... no necesitan a la IA. Se contesta el primer "gracias" o "chau", y lo demás queda en visto.
  SELECT m.texto INTO v_ultima FROM mensajes m
   WHERE m.contacto_id = quien.id AND m.direccion = 'salida' AND m.sesion = quien.sesion ORDER BY m.id DESC LIMIT 1;
  SELECT m.texto INTO v_anterior FROM mensajes m
   WHERE m.contacto_id = quien.id AND m.estado = 'atendido' AND m.sesion = quien.sesion ORDER BY m.id DESC LIMIT 1;
  IF es_cortesia(v_texto) AND v_ultima !~ '\?' AND (solicitud_vigente(quien.id)).contacto_id IS NULL THEN
    v_gestos := cfg.gestos AND quien.id ~ '^(telegram|web):';
    SELECT * INTO v_msj FROM mensajes x WHERE x.contacto_id = quien.id AND x.estado = 'pendiente' ORDER BY x.id DESC LIMIT 1;
    UPDATE mensajes SET estado = 'atendido', revision = 'cortesia' WHERE contacto_id = quien.id AND estado = 'pendiente';
    v_adorno := jsonb_build_object('reaccion', jsonb_build_object('mensaje', numero_en_chat(v_msj.externo_id), 'emoji', reaccion_para(v_texto)));
    IF es_cortesia(v_anterior) THEN  -- ya se despidieron: basta con una reacción
      IF NOT v_gestos THEN RETURN NULL; END IF;
      UPDATE mensajes SET gestos = v_adorno WHERE id = v_msj.id;
      RETURN jsonb_build_object('contacto', quien.id, 'gestos', v_adorno);
    END IF;
    v_rapida := CASE
      WHEN normalizar(v_texto) ~ '(chau|adios|hasta|nos vemos)' THEN (ARRAY['Hasta luego, que le vaya bien.', 'Que esté bien. Hasta luego.', 'Hasta pronto.'])[1 + floor(random() * 3)::int]
      WHEN normalizar(v_texto) ~ '(gracias|amable)' THEN (ARRAY['Con gusto.', 'A usted.', 'Para servirle.', 'De nada, que esté bien.'])[1 + floor(random() * 4)::int] END;
    IF v_rapida IS NULL THEN
      IF NOT v_gestos THEN RETURN NULL; END IF;
      UPDATE mensajes SET gestos = v_adorno WHERE id = v_msj.id;
      RETURN jsonb_build_object('contacto', quien.id, 'gestos', v_adorno);
    END IF;
    v_adorno := CASE WHEN v_gestos AND normalizar(v_texto) ~ '\m(chau|chao|adios|hasta (luego|pronto)|nos vemos)\M' AND cabe_sticker(quien.id, 'adios') THEN jsonb_build_object('sticker', 'adios') END;
    INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, gestos, creado_en)
    VALUES (quien.id, 'salida', v_rapida, 'enviado', quien.sesion, 'cortesia', v_adorno, ahora()) RETURNING id INTO v_id;
    RETURN jsonb_strip_nulls(jsonb_build_object('contacto', quien.id, 'respuesta', v_rapida, 'salida_id', v_id, 'gestos', v_adorno));
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object('de', u.de, 'texto', u.texto) ORDER BY u.id), '[]') INTO v_historial
  FROM (
    SELECT m.id, CASE m.direccion WHEN 'entrada' THEN 'paciente' ELSE 'asistente' END AS de, left(m.texto, 800) AS texto
    FROM mensajes m
    WHERE m.contacto_id = quien.id AND m.sesion = quien.sesion AND (m.direccion = 'salida' OR m.estado = 'atendido')
    ORDER BY m.id DESC LIMIT cfg.mensajes_historial
  ) u;

  -- Si trae varias preguntas, van numeradas: así cada respuesta puede citar la suya.
  SELECT count(*) FILTER (WHERE m.texto ~ '[?¿]') INTO v_preguntas FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente';
  IF v_preguntas > 1 THEN
    SELECT string_agg(u.n || ') ' || u.texto, E'\n' ORDER BY u.n) INTO v_texto
    FROM (SELECT row_number() OVER (ORDER BY m.id) AS n, m.texto FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente') u;
    v_texto := right(v_texto, 3000);
  END IF;

  UPDATE mensajes SET estado = 'atendido', turno = quien.turno + 1 WHERE contacto_id = quien.id AND estado = 'pendiente';
  UPDATE contactos
     SET turno = quien.turno + 1, ocupado_hasta = ahora() + make_interval(secs => cfg.segundos_turno)
   WHERE id = quien.id;

  v_cruce := se_cruzo(quien.id, quien.turno + 1);
  RETURN jsonb_build_object(
    'contacto', quien.id,
    'turno', quien.turno + 1,
    'inicio', extract(epoch FROM clock_timestamp()),  -- para no contestar más rápido de lo que alguien escribe
    'linea_de_ayuda', cfg.linea_de_ayuda,  -- va dentro de las instrucciones de la IA
    'contexto', contexto(quien.id)
      || CASE WHEN v_cruce THEN E'\nEscribió esto antes de leer tu último mensaje: se cruzaron. Lo que ya le contestaste ahí vale, no lo repitas ni vuelvas a pedir lo mismo. Contesta solo lo nuevo; si no trae nada nuevo, usa [sin respuesta].'
              WHEN pide_el_nombre(v_ultima) THEN E'\nEn tu último mensaje ya le pediste el nombre. Pídelo otra vez solo si ahora avanzó con la cita. Si habló de otra cosa, contesta eso y no insistas.' ELSE '' END
      || coalesce(E'\nTe escribe en ' || otro_idioma(v_texto) || ': contesta todo en ' || otro_idioma(v_texto) || ', también el saludo y tu presentación.', '')
      || CASE WHEN EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'entrada' AND m.turno = quien.turno + 1 AND m.tipo = 'audio')
              THEN E'\nLo dijo en una nota de voz pasada a texto: puede traer palabras mal escuchadas, sobre todo nombres. Guíate por el sentido, sin señalarlo.' ELSE '' END
      || CASE WHEN cfg.gestos AND quien.id NOT LIKE 'whatsapp:%' AND toca_mandar_precios(quien.id, v_texto)
              THEN E'\nPidió los precios: junto a tu respuesta le llega una imagen con todos los tratamientos y sus precios. Preséntala en una sola frase, sin listarlos.' ELSE '' END
      || CASE WHEN v_preguntas > 1 THEN E'\nTe llegaron varios mensajes, numerados. Contesta cada pregunta en su propio párrafo y empiézalo con el número del mensaje, así: [a 1], [a 2]. Le llegará citando su mensaje.' ELSE '' END || CASE WHEN v_demora > interval '10 minutes' THEN format(E'\nSu mensaje esperó %s sin respuesta: discúlpate por la demora en pocas palabras.',
      CASE WHEN v_demora < interval '90 minutes' THEN round(extract(epoch FROM v_demora) / 60) || ' minutos' ELSE round(extract(epoch FROM v_demora) / 3600) || ' horas' END) ELSE '' END,
    'entrada', jsonb_build_object('conversacion', v_historial, 'mensaje_nuevo', v_texto)::text);
END $$;

-- Lo que contestó la consulta corta: "seguir" o "ignorar". Si falló, se ignora.
CREATE OR REPLACE FUNCTION decidir_vuelta(p_contacto text, p_hasta bigint, p_decision text, p_fallo boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  quien contactos;
  r     jsonb;
BEGIN
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  IF silencio(quien) IS NOT NULL THEN
    IF NOT coalesce(p_fallo, false) AND normalizar(p_decision) ~ '^\W*seguir\M' THEN
      PERFORM levantar_silencio(quien.id);
      UPDATE contactos SET desvios = greatest(desvios - 1, 0) WHERE id = quien.id;  -- volvió en serio: merece al menos una respuesta
      r := tomar_turno(quien.id, NULL);
      RETURN r || CASE WHEN r ? 'contexto' THEN jsonb_build_object('contexto', (r->>'contexto')
        || E'\nHabía quedado sin respuesta y quiere volver. Retoma con naturalidad, sin reproches: contesta lo que trae o pregúntale qué necesita.') ELSE '{}' END;
    ELSE
      UPDATE mensajes SET estado = 'descartado', revision = 'visto'
       WHERE contacto_id = quien.id AND direccion = 'entrada' AND estado = 'pendiente' AND id <= p_hasta;
      IF NOT coalesce(p_fallo, false) AND normalizar(p_decision) ~ '^\W*ignorar\M' THEN PERFORM sumar_falta(quien.id); END IF;
      RETURN NULL;
    END IF;
  END IF;
  RETURN tomar_turno(quien.id, NULL);
END $$;

-- ¿Escribió todo el turno antes de poder leer la respuesta anterior? Los dos mensajes se cruzaron en el camino.
CREATE OR REPLACE FUNCTION se_cruzo(p_contacto text, p_turno integer) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce(bool_and(numero_en_chat(m.externo_id) < numero_en_chat(a.externo_id) OR m.creado_en < a.creado_en + interval '2 seconds'), false)
  FROM mensajes m CROSS JOIN LATERAL (SELECT x.externo_id, x.creado_en FROM mensajes x
         WHERE x.contacto_id = p_contacto AND x.direccion = 'salida' AND x.turno < p_turno ORDER BY x.id DESC LIMIT 1) a
  WHERE m.contacto_id = p_contacto AND m.direccion = 'entrada' AND m.turno = p_turno AND numero_en_chat(m.externo_id) IS NOT NULL;
$$;

-- ¿Pide la lista de precios? Preguntar por un tratamiento, o cuánto cuesta uno solo, se contesta con palabras.
CREATE OR REPLACE FUNCTION pide_los_precios(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT (t ~ '\m(cual|cuales|que|da|das|dan|dame|deme|dim?e|digame|pas\w+|mand\w+|envi\w+|muestr\w+|ver|saber|conocer|quier\w+|quisiera|tiene|tienen|lista|info|informacion|sus|todos)\M.{0,40}\m(precios|tarifas|costos)\M'
          OR t ~ '^\W*(\w+\W+){0,2}(precios|tarifas)(\W+\w+){0,2}\W*$'
          OR t ~ 'lista de (tratamientos|servicios)'
          OR t ~ 'cuanto (cuestan|cuesta|valen|vale|cobran|sale|salen).{0,30}\m(tratamientos|servicios|todo|todos)\M'
          OR t ~ '\m(tratamientos|servicios)\M.{0,40}cuanto (cuestan|valen|cobran|salen)')
     AND (t !~ '\m(limpi|curac|blanque|ortodon|bracket|alineador|extrac|endodon|conducto|evaluac|caries|sarro|muela|resina|implante)' OR t ~ '\m(todos|todas|lista)\M')
     AND t !~ '(precios|tarifas|costos) (son|estan|incluyen|suben|cambian|varian)|\m(car[oa]s?|barat|elevad|descuento|rebaj)'
  FROM (SELECT normalizar(p)) AS x(t);
$$;

-- La imagen de precios va solo cuando la piden. Si ya se envió, también si piden que se la manden otra vez.
CREATE OR REPLACE FUNCTION toca_mandar_precios(p_contacto text, p_texto text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT pide_los_precios(p_texto)
      OR (t ~ '(otra vez|de nuevo|nuevamente|reenvi|vuelv\w+ a (mand|envi|pas))' AND t ~ '(imagen|foto|lista|precios|tarifas)' AND t !~ 'por ?que|\mno (me|la|las|lo|los)\M'
          AND EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = p_contacto AND m.gestos->'imagen'->>'tipo' = 'precios'))
  FROM (SELECT normalizar(p_texto)) AS x(t);
$$;

CREATE OR REPLACE FUNCTION esta_bromeando(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT normalizar(p) ~ '(j+[aeiu]+){2,}|(ha){2,}|\m(lol|xd+)\M|brom[aei]|chiste|gracios|que risa' OR p ~ '[😂🤣😄😆😹]';
$$;

-- Con un reclamo o una urgencia abierta no caben adornos.
CREATE OR REPLACE FUNCTION momento_serio(p_contacto text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM derivaciones d WHERE d.contacto_id = p_contacto AND d.atendida_en IS NULL AND (d.urgente OR d.creada_en > ahora() - interval '30 minutes'));
$$;

-- Los stickers son para momentos puntuales: cada uno una vez, y no más de dos por conversación.
CREATE OR REPLACE FUNCTION cabe_sticker(p_contacto text, p_cual text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT NOT momento_serio(p_contacto) AND count(*) < 2 AND NOT coalesce(bool_or(m.gestos->>'sticker' = p_cual), false)
  FROM mensajes m JOIN contactos c ON c.id = m.contacto_id AND c.sesion = m.sesion WHERE c.id = p_contacto AND m.gestos ? 'sticker';
$$;

-- Los datos de las imágenes. Las dibuja el nodo que responde.
CREATE OR REPLACE FUNCTION pie_de_imagen() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT negocio || CASE WHEN es_demo THEN '. Demostración: esta clínica es ficticia' ELSE '' END FROM configuracion;
$$;

CREATE OR REPLACE FUNCTION tarjeta_cita(p_cita integer, p_titulo text) RETURNS jsonb LANGUAGE sql STABLE SET timezone FROM CURRENT AS $$
  SELECT jsonb_build_object('tipo', 'cita', 'titulo', p_titulo, 'dia', split_part(dia_texto(c.inicio::date), ' ', 1), 'numero', extract(day FROM c.inicio)::int,
           'mes', split_part(dia_texto(c.inicio::date), ' ', 4), 'hora', hora_texto(c.inicio::time), 'servicio', s.nombre, 'paciente', c.paciente,
           'cita', c.id, 'direccion', cfg.direccion, 'pie', pie_de_imagen())
  FROM citas c JOIN servicios s ON s.id = c.servicio_id, configuracion cfg WHERE c.id = p_cita;
$$;

CREATE OR REPLACE FUNCTION tarjeta_precios() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('tipo', 'precios', 'titulo', 'Tratamientos y precios', 'pie', pie_de_imagen(),
           'filas', jsonb_agg(jsonb_build_object('nombre', s.nombre, 'precio', precio_texto(s), 'detalle', s.duracion_minutos || ' min' || CASE WHEN s.requiere_evaluacion THEN ', con evaluación previa' ELSE '' END) ORDER BY s.id))
  FROM servicios s WHERE s.activo;
$$;

-- Con qué acompañar la respuesta. La IA propone con marcas; aquí se decide si corresponde.
CREATE OR REPLACE FUNCTION gestos_del_turno(p_contacto text, p_turno integer, p_propuesta text, p_texto text, p_callado boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE AS $$
DECLARE
  m         mensajes;
  a         acciones;
  v_serio   boolean;
  v_emoji   text := replace(substring(p_propuesta FROM '(?i)\[ ?reacci[oó]n:? *([^\] ]+) ?\]'), E'\uFE0F', '');
  v_sticker text := lower(substring(p_propuesta FROM '(?i)\[ ?sticker:? *([a-z]+) ?\]'));
  v_imagen  jsonb;
  v_dijo    text;
  v_partes  text[] := regexp_split_to_array(btrim(coalesce(p_texto, ''), E' \n'), '\n{2,}');
  v_citas   jsonb := '[]';
  v_n       integer;
  v_cita    bigint;
  v_suelta  bigint;
BEGIN
  SELECT * INTO m FROM mensajes x WHERE x.contacto_id = p_contacto AND x.direccion = 'entrada' AND x.turno = p_turno ORDER BY x.id DESC LIMIT 1;
  SELECT * INTO a FROM acciones x WHERE x.contacto_id = p_contacto AND x.turno = p_turno AND x.accion <> 'cancelar' ORDER BY x.id DESC LIMIT 1;
  SELECT string_agg(x.texto, ' ' ORDER BY x.id) INTO v_dijo FROM mensajes x WHERE x.contacto_id = p_contacto AND x.direccion = 'entrada' AND x.turno = p_turno;
  v_serio := momento_serio(p_contacto);

  IF a.id IS NOT NULL THEN
    v_emoji := '🎉';
    v_imagen := tarjeta_cita(a.cita_id, CASE a.accion WHEN 'agendar' THEN 'Cita registrada' ELSE 'Cita cambiada' END);
  ELSIF v_serio THEN
    v_emoji := NULL;
  ELSIF p_callado THEN
    v_emoji := CASE WHEN v_emoji = ANY (ARRAY['👍', '❤', '🙏', '😁', '😢', '🎉', '👌', '👏', '🤗']) THEN v_emoji ELSE reaccion_para(m.texto) END;
  ELSIF v_emoji IS NULL AND normalizar(m.texto) !~ '(duele|dolor|no aguanto|se me (rompio|partio|cayo|quebro))' THEN
    NULL;
  ELSIF v_emoji <> ALL (ARRAY['👍', '❤', '🙏', '😁', '😢', '🎉', '👌', '👏', '🤗']) OR EXISTS (  -- de vez en cuando, no en cada mensaje
          SELECT 1 FROM mensajes x WHERE x.contacto_id = p_contacto AND x.turno BETWEEN p_turno - 2 AND p_turno - 1 AND x.gestos ? 'reaccion') THEN
    v_emoji := NULL;
  ELSE
    v_emoji := coalesce(v_emoji, '😢');  -- a un dolor se reacciona aunque a la IA se le olvide
  END IF;
  IF v_imagen IS NULL AND NOT p_callado AND toca_mandar_precios(p_contacto, v_dijo) THEN v_imagen := tarjeta_precios(); END IF;

  -- La IA propone el sticker; aquí se comprueba que el momento sea ese.
  IF NOT ya_se_presento(p_contacto) AND es_saludo(v_dijo) THEN v_sticker := 'saludo'; END IF;
  IF v_imagen IS NOT NULL OR p_propuesta ~* '\[ ?(otro tema|falta de respeto)' OR NOT cabe_sticker(p_contacto, v_sticker)
     OR NOT coalesce(CASE v_sticker WHEN 'saludo' THEN NOT p_callado AND es_saludo(v_dijo) WHEN 'risa' THEN esta_bromeando(v_dijo)
                                    WHEN 'animo' THEN NOT p_callado AND normalizar(v_dijo) ~ 'mied|panico|nervi|terror|temor|asust|fobia|ansiedad' END, false) THEN
    v_sticker := NULL;
  END IF;
  IF v_sticker IS NOT NULL THEN v_emoji := NULL; END IF;  -- un solo gesto a la vez

  -- Cita el mensaje que contesta: si la IA lo marcó, o si se cruzaron, tardó o quedó algo atrás.
  IF NOT p_callado THEN
    IF se_cruzo(p_contacto, p_turno) OR (SELECT min(x.creado_en) < ahora() - interval '2 minutes' FROM mensajes x WHERE x.contacto_id = p_contacto AND x.direccion = 'entrada' AND x.turno = p_turno) THEN
      SELECT numero_en_chat(x.externo_id) INTO v_suelta FROM mensajes x WHERE x.contacto_id = p_contacto AND x.direccion = 'entrada' AND x.turno = p_turno
       ORDER BY habla_del_negocio(x.texto) DESC, x.id DESC LIMIT 1;
    END IF;
    FOR i IN 1 .. cardinality(v_partes) LOOP
      v_n := substring(v_partes[i] FROM '^\[ ?a ?(\d{1,2}) ?\]');
      v_cita := NULL;
      IF v_n IS NOT NULL THEN
        SELECT numero_en_chat(u.externo_id) INTO v_cita FROM (SELECT x.externo_id, row_number() OVER (ORDER BY x.id) AS n FROM mensajes x
          WHERE x.contacto_id = p_contacto AND x.direccion = 'entrada' AND x.turno = p_turno) u WHERE u.n = v_n;
      ELSIF v_suelta IS NOT NULL AND v_partes[i] !~* 'asistente virtual' THEN
        v_cita := v_suelta;
      END IF;
      IF v_cita IS NOT NULL THEN v_suelta := NULL; END IF;
      v_citas := v_citas || jsonb_build_array(v_cita);
    END LOOP;
  END IF;

  RETURN nullif(jsonb_strip_nulls(jsonb_build_object(
    'reaccion', CASE WHEN v_emoji IS NOT NULL THEN jsonb_build_object('mensaje', numero_en_chat(m.externo_id), 'emoji', v_emoji) END,
    'responder_a', CASE WHEN v_citas @? '$[*] ? (@ != null)' THEN v_citas END,
    'sticker', v_sticker, 'imagen', v_imagen)), '{}');
END $$;

-- Última revisión antes de responder. También libera el turno.
CREATE OR REPLACE FUNCTION cerrar_turno(p_contacto text, p_turno integer, p_respuesta text, p_fallo boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg          configuracion;
  quien        contactos;
  p            solicitudes;
  -- La IA empieza con una marca, como [otro tema], cuando el mensaje no era para la clínica. El paciente no la ve, ni siquiera cortada.
  v_marca      text := lower(substring(p_respuesta FROM '(?i)\[ ?(otro tema|falta de respeto|sin respuesta) ?\]'));
  v_texto      text := limpiar_respuesta(regexp_replace(regexp_replace(regexp_replace(p_respuesta, '\[[^\]\n]{0,40}$', ''), '\[ ?(otro tema|falta de respeto|sin respuesta|reacci[oó]n[^\]\n]*|sticker[^\]\n]*|imagen[^\]\n]*) ?\] ?:?', '', 'gi'), '^\s*(\[(?! ?a ?\d)[^\]\n]{0,40}\]\s*:?\s*)+', ''));
  v_fallo      boolean;
  v_reabrir    boolean := false;
  v_callar     boolean := false;
  v_desvios    smallint;
  v_revision   text;
  v_oficial    text;
  v_incompleta boolean;
  v_compacto   text;
  v_presenta   text;
  v_doble      text[];
  v_entrada    text;
  v_gestos     jsonb;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  v_desvios := quien.desvios;
  IF v_texto = '' AND v_marca IS NULL AND p_respuesta ~* '\[ ?reacci[oó]n' THEN v_marca := 'sin respuesta'; END IF;  -- solo reaccionó
  IF v_texto = '' AND v_marca IN ('otro tema', 'falta de respeto') THEN
    v_texto := 'Eso no lo veo por aquí. Si necesita algo de la clínica, me avisa.';
  END IF;
  v_fallo := coalesce(p_fallo, false) OR muestra_lo_interno(v_texto) OR (v_texto = '' AND v_marca IS DISTINCT FROM 'sin respuesta');

  -- Si el flujo repite este paso, devuelve lo mismo: no se responde dos veces.
  PERFORM 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida' AND m.turno = p_turno;
  IF NOT FOUND THEN
    p := solicitud_vigente(quien.id);
    SELECT string_agg(m.texto, ' ' ORDER BY m.id) INTO v_entrada FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'entrada' AND m.turno = p_turno;
    v_compacto := regexp_replace(lower(v_texto), '[\s.]', '', 'g');

    SELECT string_agg(a.confirmacion, E'\n\n' ORDER BY a.id),
           bool_or(v_compacto !~ ('(^|\D)' || a.cita_id || '(\D|$)')
                   OR (a.accion <> 'cancelar'
                       AND position(regexp_replace(hora_texto(a.inicio::time), '[\s.]', '', 'g') IN v_compacto) = 0
                       AND position(to_char(a.inicio, 'HH24:MI') IN v_compacto) = 0))
      INTO v_oficial, v_incompleta
      FROM acciones a WHERE a.contacto_id = quien.id AND a.turno = p_turno;
    IF v_oficial IS NOT NULL AND p.turno = p_turno THEN  -- además dejó otra solicitud por confirmar
      v_oficial := v_oficial || E'\n\n' || 'Falta confirmar: ' || con_punto(p.resumen) || ' ¿Confirma?';
    END IF;

    IF v_oficial IS NOT NULL AND (v_fallo OR v_texto = '' OR v_incompleta) THEN
      -- La cita sí se registró: el paciente recibe los datos exactos aunque la IA haya fallado.
      v_texto := v_oficial;
      v_revision := 'confirmacion_oficial';

    ELSIF v_oficial IS NULL AND quien.con_recepcion_hasta > ahora() THEN
      v_callar := true;  -- mientras pensaba, le contestó una persona
      v_revision := 'recepcion';

    ELSIF v_oficial IS NULL AND quien.repensado < 2 AND quien.id NOT LIKE 'prueba:%'
          AND EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente') THEN
      -- Llegó algo más mientras pensaba: se descarta esta respuesta y se contesta todo junto.
      v_callar := true;
      v_reabrir := true;
      v_revision := 'junta';

    ELSIF v_fallo THEN
      IF EXISTS (SELECT 1 FROM (SELECT m.revision, m.creado_en FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida' ORDER BY m.id DESC LIMIT 1) u
                     WHERE u.revision IN ('espere', 'fallo') AND u.creado_en > ahora() - interval '10 minutes') THEN
        PERFORM avisar_a_recepcion(quien.id, 'El asistente se quedó sin conexión y no pudo responderle.', false, 'sistema');
        v_texto := 'Sigo con problemas de conexión y no puedo responderle ahora. Ya le avisé a recepción para que le escriba una persona.';
        v_revision := 'fallo';
      ELSIF quien.id LIKE 'prueba:%' THEN  -- en el editor de n8n nadie lo intenta otra vez
        v_texto := 'Disculpe, tuve un problema y no pude responderle. ¿Me lo escribe otra vez en un minuto?';
        v_revision := 'fallo';
      ELSE
        -- El paciente no tiene que repetir nada: se vuelve a intentar solo.
        v_texto := 'Deme un momento, por favor. Ya le respondo.';
        v_revision := 'espere';
        v_reabrir := true;
      END IF;

    ELSIF v_oficial IS NULL AND (
        -- Dice que registró o cambió una cita, y no pasó.
        (da_por_hecho(v_texto, 'agendad|reservad|registrad|confirmad|programad|reprogramad|cambiad',
                               'agendé|reservé|registré|confirmé|programé|reprogramé|cambié')
         AND (p.accion IN ('agendar', 'cambiar') OR citas_vigentes(quien.id) IS NULL)
         AND NOT EXISTS (SELECT 1 FROM citas c WHERE c.contacto_id = quien.id AND c.estado = 'confirmada' AND c.inicio > ahora()
                          AND v_compacto ~ ('(^|\D)' || c.id || '(\D|$)')))
        OR
        -- Dice que canceló una cita, y no pasó.
        (da_por_hecho(v_texto, 'cancelad|anulad', 'cancelé|anulé')
         AND NOT EXISTS (SELECT 1 FROM acciones a WHERE a.contacto_id = quien.id AND a.accion = 'cancelar'
                          AND a.creada_en > ahora() - interval '24 hours'))) THEN
      v_texto := CASE WHEN p.contacto_id IS NOT NULL
        THEN 'Todavía no está registrado. ' || con_punto(p.resumen) || ' ¿Me confirma?'
        ELSE 'Disculpe, todavía no he registrado ningún cambio en sus citas. ¿Qué servicio, día y hora prefiere?' END;
      v_revision := 'afirmacion_falsa';

    ELSIF v_oficial IS NULL AND v_marca IN ('otro tema', 'falta de respeto') THEN
      -- Las primeras veces se le redirige. Si insiste, se le avisa una vez y después queda en visto.
      v_desvios := v_desvios + 1;
      IF v_desvios >= cfg.desvios_maximos THEN
        v_revision := 'visto';
        v_callar := coalesce(quien.visto_avisado_en > ahora() - make_interval(hours => cfg.horas_en_visto), false);
        v_texto := CASE v_marca
          WHEN 'falta de respeto' THEN 'Prefiero que nos tratemos con respeto, así que por ahora no voy a seguir respondiéndole. Si necesita una cita o una consulta de la clínica, escríbame y con gusto le atiendo.'
          ELSE 'Por aquí solo puedo ayudarle con temas de la clínica, así que por ahora no voy a seguir respondiéndole. Si necesita una cita o tiene una consulta dental, escríbame y con gusto le atiendo.' END;
      END IF;

    ELSIF v_oficial IS NULL AND v_marca = 'sin respuesta' THEN
      v_callar := true;
      v_revision := 'visto';

    ELSIF v_oficial IS NULL AND pide_el_nombre(v_texto) AND NOT habla_del_negocio(v_entrada) AND normalizar(v_entrada) !~ '\d|\m(si|ok|ya|dale|hoy|manana|tarde|noche|hora|lunes|martes|miercoles|jueves|viernes|sabado|domingo)\M'
          AND pide_el_nombre((SELECT m.texto FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida' AND m.turno < p_turno ORDER BY m.id DESC LIMIT 1)) THEN
      -- Ya se lo pidió en el mensaje anterior, y la persona habló de otra cosa: no se insiste.
      v_callar := se_cruzo(quien.id, p_turno);
      v_revision := CASE WHEN v_callar THEN 'cruce' ELSE 'insiste' END;
      v_texto := coalesce((SELECT string_agg(o, ' ') FROM regexp_split_to_table(v_texto, '(?<=[.?!])\s+') AS o WHERE NOT pide_el_nombre(o)), 'Entiendo. Cuando quiera, seguimos con su cita.');

    ELSIF (SELECT count(*) = 2 AND bool_and(normalizar(u.texto) = normalizar(v_texto))
             FROM (SELECT m.texto FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida'
                      AND m.sesion = quien.sesion ORDER BY m.id DESC LIMIT 2) u) THEN
      -- Tercera vez con la misma respuesta: la conversación no avanza.
      PERFORM avisar_a_recepcion(quien.id, 'La conversación no avanza: el asistente repitió la misma respuesta.', false, 'sistema');
      v_texto := 'Creo que no estoy resolviendo su consulta. Ya le avisé a recepción para que la vea una persona.';
      v_revision := 'atascado';
    END IF;

    IF v_marca IS NULL AND NOT v_reabrir AND NOT v_fallo THEN v_desvios := greatest(v_desvios - 1, 0); END IF;  -- volvió al tema

    -- Si dice que ya avisó a recepción y no lo hizo, el aviso se deja aquí: lo prometido se cumple.
    IF NOT v_fallo AND NOT v_reabrir AND dice_que_aviso(v_texto) AND NOT EXISTS (
        SELECT 1 FROM derivaciones d WHERE d.contacto_id = quien.id AND d.atendida_en IS NULL
           AND d.creada_en >= coalesce(quien.ocupado_hasta - make_interval(secs => cfg.segundos_turno), ahora())) THEN
      PERFORM avisar_a_recepcion(quien.id, (SELECT 'Escribió: ' || string_agg(m.texto, ' ' ORDER BY m.id) FROM mensajes m
                                             WHERE m.contacto_id = quien.id AND m.direccion = 'entrada' AND m.turno = p_turno), false, 'sistema');
    END IF;

    -- "Buenas tardes, soy el asistente virtual..." y otra vez "Hola": se queda un solo saludo.
    v_doble := regexp_match(v_texto, '^([^\n]*asistente virtual[^\n]*)\n\n\W*(?:hola|buen(?:os|as)? (?:d[ií]as?|tardes?|noches?))\M[,.! ]*(.+)$', 'i');
    IF v_doble IS NOT NULL THEN v_texto := v_doble[1] || E'\n\n' || mayuscula(v_doble[2]); END IF;

    -- El paciente siempre sabe que habla con un asistente virtual.
    IF NOT v_callar AND v_revision IS DISTINCT FROM 'espere' AND v_revision IS DISTINCT FROM 'fallo'
       AND v_texto !~* '(asistente|assistente|assistant) virtu|virtual assist' AND NOT ya_se_presento(quien.id) THEN
      v_presenta := format('soy el asistente virtual de %s%s.', cfg.negocio, CASE WHEN cfg.es_demo THEN ' (demostración)' ELSE '' END);
      -- En una urgencia, lo primero que se lee es qué hacer.
      IF EXISTS (SELECT 1 FROM derivaciones d WHERE d.contacto_id = quien.id AND d.urgente AND d.atendida_en IS NULL) THEN
        v_texto := v_texto || E'\n\n' || mayuscula(v_presenta);
      ELSE
        v_texto := regexp_replace(v_texto, '^\W*(hola|buen(os|as)? (d[ií]as?|tardes?|noches?))\M[,.! ]*', '', 'i');
        v_texto := concat_ws(E'\n\n', saludo() || ', ' || v_presenta, nullif(mayuscula(v_texto), ''));
      END IF;
    END IF;

    IF cfg.gestos AND NOT v_reabrir AND (v_revision IS NULL OR v_revision IN ('confirmacion_oficial', 'insiste') OR v_marca = 'sin respuesta') THEN
      v_gestos := gestos_del_turno(quien.id, p_turno, p_respuesta, v_texto, v_callar);
    END IF;
    v_texto := regexp_replace(v_texto, '(^|\n)\[ ?a ?\d{1,2} ?\] *', '\1', 'g');

    IF NOT v_callar THEN
      INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, turno, revision, gestos, creado_en)
      VALUES (quien.id, 'salida', v_texto, 'enviado', quien.sesion, p_turno, v_revision, v_gestos, ahora());
    ELSIF NOT v_reabrir THEN
      UPDATE mensajes SET revision = v_revision, gestos = v_gestos WHERE contacto_id = quien.id AND direccion = 'entrada' AND turno = p_turno;
    END IF;
    IF v_fallo OR v_reabrir THEN
      DELETE FROM solicitudes WHERE contacto_id = quien.id AND turno = p_turno;  -- no vio el resumen: no puede confirmarlo
    END IF;
    IF v_reabrir THEN
      UPDATE mensajes SET estado = 'pendiente', listo_en = CASE WHEN v_revision = 'espere' THEN ahora() + interval '25 seconds' ELSE listo_en END
       WHERE contacto_id = quien.id AND direccion = 'entrada' AND turno = p_turno AND estado = 'atendido';
    END IF;
    UPDATE contactos SET desvios = v_desvios, repensado = CASE WHEN v_revision = 'junta' THEN repensado + 1 ELSE 0 END,
      en_visto_hasta = CASE WHEN v_revision = 'visto' AND v_desvios >= cfg.desvios_maximos THEN ahora() + make_interval(hours => cfg.horas_en_visto) ELSE en_visto_hasta END,
      visto_avisado_en = CASE WHEN v_revision = 'visto' AND NOT v_callar THEN ahora() ELSE visto_avisado_en END
     WHERE id = quien.id;
    IF v_revision = 'visto' AND v_desvios >= cfg.desvios_maximos THEN
      UPDATE contactos SET silencio_desde = ahora(), consultas_vuelta = 0 WHERE id = quien.id;
      PERFORM sumar_falta(quien.id);
    END IF;
  END IF;

  UPDATE contactos SET ocupado_hasta = NULL WHERE id = quien.id AND turno = p_turno;

  RETURN jsonb_build_object('revision', v_revision, 'por_confirmar', false,
      'pendientes', (SELECT count(*) FROM mensajes x WHERE x.contacto_id = quien.id AND x.estado = 'pendiente'),
      'ultimo', (SELECT max(x.id) FROM mensajes x WHERE x.contacto_id = quien.id AND x.estado = 'pendiente'),
      'espera', segundos_que_faltan(quien.id))
    || coalesce((SELECT jsonb_build_object('gestos', x.gestos) FROM mensajes x WHERE x.contacto_id = quien.id AND x.turno = p_turno AND x.gestos IS NOT NULL ORDER BY x.id DESC LIMIT 1), '{}')
    || coalesce((
      SELECT jsonb_build_object('salida_id', m.id, 'respuesta', m.texto, 'revision', m.revision,
        -- ¿El mensaje termina pidiendo un sí? Entonces el canal puede mostrar botones.
        'por_confirmar', coalesce(m.revision, '') NOT IN ('atascado', 'espere', 'visto') AND EXISTS (
          SELECT 1 FROM solicitud_vigente(quien.id) s WHERE s.turno = p_turno OR (s.contacto_id IS NOT NULL AND m.texto ~* 'confirm[^.?]*\?')))
      FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida' AND m.turno = p_turno), '{}');
END $$;

-- ===========================================================================
-- Solo para las pruebas (contactos "prueba:...")
-- ===========================================================================

CREATE OR REPLACE FUNCTION estado_prueba(p_contacto text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
  SELECT jsonb_build_object(
    'citas', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'servicio', c.servicio_id, 'paciente', c.paciente,
                'fecha', c.inicio::date, 'hora', to_char(c.inicio, 'HH24:MI'), 'estado', c.estado) ORDER BY c.id), '[]')
                FROM citas c WHERE c.contacto_id = q.id),
    'pendiente', (SELECT s.accion FROM solicitudes s WHERE s.contacto_id = q.id),
    'derivaciones', (SELECT count(*) FROM derivaciones d WHERE d.contacto_id = q.id),
    'urgentes', (SELECT count(*) FROM derivaciones d WHERE d.contacto_id = q.id AND d.urgente),
    'revisiones', (SELECT coalesce(jsonb_agg(m.revision ORDER BY m.id), '[]') FROM mensajes m WHERE m.contacto_id = q.id AND m.revision IS NOT NULL),
    'en_pausa', coalesce(q.pausado_hasta > ahora(), false))
  FROM contactos q WHERE q.id = p_contacto AND q.id LIKE 'prueba:%';
$$;

CREATE OR REPLACE FUNCTION proximos_dias_abiertos(p_cuantos integer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
  SELECT jsonb_agg(jsonb_build_object('fecha', f.fecha, 'dia', dia_texto(f.fecha)) ORDER BY f.fecha)
  FROM (
    SELECT ahora()::date + n AS fecha FROM generate_series(1, 30) AS n
    WHERE extract(isodow FROM ahora()::date + n) <= 5 AND EXISTS (SELECT 1 FROM bloques(ahora()::date + n))
    ORDER BY n LIMIT p_cuantos
  ) f;
$$;

-- Sin argumento borra todas las conversaciones de prueba y sus citas.
CREATE OR REPLACE FUNCTION borrar_pruebas(p_contacto text DEFAULT NULL) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_borrados integer;
BEGIN
  DELETE FROM citas WHERE contacto_id LIKE 'prueba:%' AND (p_contacto IS NULL OR contacto_id = p_contacto);
  DELETE FROM contactos WHERE id LIKE 'prueba:%' AND (p_contacto IS NULL OR id = p_contacto);
  GET DIAGNOSTICS v_borrados = ROW_COUNT;
  RETURN v_borrados;
END $$;

-- ===========================================================================
-- Permisos: n8n solo puede llamar a estas funciones y a las de los archivos de cada canal
-- ===========================================================================

REVOKE ALL ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;

GRANT USAGE ON SCHEMA public TO citas_bot;
GRANT EXECUTE ON FUNCTION
  recibir_mensaje(text, text, text, text, text, jsonb),
  tomar_turno(text, bigint),
  decidir_vuelta(text, bigint, text, boolean),
  cerrar_turno(text, integer, text, boolean),
  horas_libres(text, text),
  preparar_cita(text, text, text, text, text),
  preparar_cambio(text, text, text, text),
  preparar_cancelacion(text, text),
  confirmar_solicitud(text),
  derivar_a_persona(text, text, boolean),
  estado_prueba(text),
  proximos_dias_abiertos(integer),
  borrar_pruebas(text)
TO citas_bot;
