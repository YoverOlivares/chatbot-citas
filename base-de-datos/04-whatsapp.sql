-- Conexión con WhatsApp. Se ejecuta después de 03-canales.sql, como superusuario.
-- Se puede volver a ejecutar para actualizar las funciones sin tocar los datos.

\set ON_ERROR_STOP on
SET ROLE citas_dueno;

-- ===========================================================================
-- Quién escribe
-- ===========================================================================

-- Desde 2026, Meta puede omitir el teléfono de quien usa nombre de usuario. Por eso se
-- guarda también su identificador, y basta uno de los dos para reconocerlo.
CREATE OR REPLACE FUNCTION contacto_de_whatsapp(p_telefono text, p_usuario text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
  v_tel text := nullif(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), '');
  v_usu text := CASE WHEN p_usuario ~ '^[A-Za-z0-9._-]{3,140}$' THEN p_usuario END;
  por_usuario  contactos;
  por_telefono contactos;
  v_id text;
BEGIN
  IF v_tel IS NULL AND v_usu IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO por_usuario FROM contactos WHERE usuario_whatsapp = v_usu FOR UPDATE;
  SELECT * INTO por_telefono FROM contactos WHERE telefono = v_tel FOR UPDATE;

  IF por_telefono.usuario_whatsapp <> v_usu THEN
    -- El número pasó a otra persona: no debe ver las citas de la anterior.
    UPDATE contactos SET telefono = NULL WHERE id = por_telefono.id;
    por_telefono := NULL;
  ELSIF por_usuario.id <> por_telefono.id THEN
    -- Era la misma persona con dos fichas: sus citas quedan en una sola.
    UPDATE citas SET contacto_id = por_usuario.id WHERE contacto_id = por_telefono.id;
    UPDATE contactos SET telefono = NULL WHERE id = por_telefono.id;
  END IF;

  v_id := coalesce(por_usuario.id, por_telefono.id);
  IF v_id IS NOT NULL THEN
    UPDATE contactos SET telefono = coalesce(v_tel, telefono), usuario_whatsapp = coalesce(v_usu, usuario_whatsapp) WHERE id = v_id;
    RETURN v_id;
  END IF;

  v_id := 'whatsapp:' || coalesce(v_tel, v_usu);
  IF v_usu IS NOT NULL AND EXISTS (SELECT 1 FROM contactos WHERE id = v_id) THEN v_id := 'whatsapp:' || v_usu; END IF;
  INSERT INTO contactos (id, telefono, usuario_whatsapp, creado_en) VALUES (v_id, v_tel, v_usu, ahora())
  ON CONFLICT DO NOTHING;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION destino_whatsapp(p_contacto text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT CASE WHEN c.telefono IS NOT NULL THEN jsonb_build_object('to', c.telefono)
              ELSE jsonb_build_object('recipient', c.usuario_whatsapp) END
  FROM contactos c WHERE c.id = p_contacto;
$$;

-- ===========================================================================
-- Lo que llega de Meta
-- ===========================================================================

-- Meta llama a la dirección con este código para comprobar que es nuestra.
CREATE OR REPLACE FUNCTION verificar_webhook(p_modo text, p_token text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(p_modo = 'subscribe' AND p_token = cfg.whatsapp_verificacion, false) FROM configuracion cfg;
$$;

CREATE OR REPLACE FUNCTION anotar_entrega_fallida(p_externo_id text, p_error text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v_contacto text;
BEGIN
  UPDATE mensajes SET estado = 'fallido', entrega_error = left(p_error, 500)
   WHERE externo_id = p_externo_id AND direccion = 'salida' AND estado <> 'fallido'
  RETURNING contacto_id INTO v_contacto;
  IF FOUND THEN
    PERFORM avisar_a_recepcion(v_contacto, 'No le llegó la respuesta del asistente: ' || left(p_error, 200), false, 'sistema');
  ELSE
    UPDATE derivaciones SET aviso_error = left(p_error, 500) WHERE aviso_externo_id = p_externo_id;
  END IF;
END $$;

-- Recibe el cuerpo completo de Meta, que puede traer varios mensajes de varias personas.
-- Devuelve una fila por cada mensaje que hay que responder.
CREATE OR REPLACE FUNCTION recibir_whatsapp(p_cuerpo jsonb) RETURNS SETOF jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg        configuracion;
  v          jsonb;
  m          jsonb;
  e          jsonb;
  r          jsonb;
  v_contacto text;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  FOR v IN
    SELECT cambio->'value'
    FROM lista(p_cuerpo->'entry') AS entrada, lista(entrada->'changes') AS cambio
    WHERE cambio->>'field' = 'messages'
      AND cambio->'value'->'metadata'->>'phone_number_id' = cfg.whatsapp_numero_id  -- solo nuestro número
  LOOP
    FOR m IN SELECT * FROM lista(v->'messages') LOOP
      CONTINUE WHEN m->>'from' = regexp_replace(cfg.whatsapp_numero, '\D', '', 'g');  -- un eco de lo que enviamos
      v_contacto := contacto_de_whatsapp(m->>'from', m->>'from_user_id');
      CONTINUE WHEN v_contacto IS NULL;

      r := recibir_mensaje(
        v_contacto,
        (SELECT c->'profile'->>'name' FROM lista(v->'contacts') AS c
          WHERE c->>'wa_id' = m->>'from' OR c->>'user_id' = m->>'from_user_id' LIMIT 1),
        m->>'id', m->>'type', m->'text'->>'body');
      CONTINUE WHEN r->>'accion' = 'ignorar';

      IF to_timestamp((m->>'timestamp')::double precision) < ahora() - interval '23 hours' THEN
        -- El asistente estuvo apagado y WhatsApp ya no permite responderle: lo ve una persona.
        UPDATE mensajes SET estado = 'descartado' WHERE id = (r->>'mensaje_id')::bigint;
        PERFORM avisar_a_recepcion(v_contacto, 'Escribió hace más de 23 horas y no se le respondió: '
          || left(coalesce(m->'text'->>'body', '(no era texto)'), 200), false, 'sistema');
        CONTINUE;
      END IF;

      RETURN NEXT r || jsonb_build_object(
        'contacto', v_contacto, 'destino', destino_whatsapp(v_contacto), 'wamid', m->>'id',
        'numero_id', cfg.whatsapp_numero_id);
    END LOOP;

    -- De los avisos de entrega solo importan los fallidos. Nunca se responden.
    FOR e IN SELECT * FROM lista(v->'statuses') LOOP
      CONTINUE WHEN e->>'status' IS DISTINCT FROM 'failed';
      PERFORM anotar_entrega_fallida(e->>'id', concat_ws(' ', e->'errors'->0->>'code',
        coalesce(e->'errors'->0->'error_data'->>'details', e->'errors'->0->>'title', 'sin detalle')));
    END LOOP;
  END LOOP;
END $$;

-- ===========================================================================
-- Conectar la cuenta (flujo "Citas · Conectar WhatsApp")
-- ===========================================================================

CREATE OR REPLACE FUNCTION datos_de_conexion() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object('cuenta', cfg.whatsapp_cuenta, 'url', cfg.whatsapp_url, 'verificacion', cfg.whatsapp_verificacion)
  FROM configuracion cfg;
$$;

CREATE OR REPLACE FUNCTION explicar_error_de_meta(p jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p IS NULL OR p = '{}' THEN 'No hubo respuesta de Meta. Revisa tu conexión a internet.'
    WHEN codigo = '190' THEN 'El token venció o está mal copiado. Genera otro en API Setup y pégalo en la credencial "Citas · WhatsApp".'
    WHEN codigo IN ('100', '803') THEN 'El WhatsApp Business Account ID no es correcto, o el token no tiene acceso a esa cuenta.'
    WHEN codigo = '10' OR codigo ~ '^2\d\d$' THEN 'Al token le faltan permisos: whatsapp_business_management y whatsapp_business_messaging.'
    ELSE 'Meta respondió: ' || coalesce(p->'body'->'error'->>'message', p->>'error', left(p::text, 200))
  END
  FROM (SELECT p->'body'->'error'->>'code' AS codigo) x;
$$;

-- Traduce las tres respuestas de Meta a un informe y guarda el número si todo está bien.
CREATE OR REPLACE FUNCTION guardar_conexion(p_numeros jsonb, p_suscripcion jsonb, p_comprobacion jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  cfg      configuracion;
  v_numero jsonb;
  v_total  integer := (SELECT count(*) FROM lista(p_numeros->'body'->'data'));
  v_pasos  jsonb := '[]';
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion FOR UPDATE;

  -- Con varios números, se conserva el que ya se usaba.
  SELECT n INTO v_numero FROM lista(p_numeros->'body'->'data') AS n
   ORDER BY n->>'id' IS NOT DISTINCT FROM cfg.whatsapp_numero_id DESC, n->>'verified_name' = 'Test Number' DESC LIMIT 1;
  v_pasos := v_pasos || CASE
    WHEN v_numero IS NOT NULL THEN jsonb_build_object('paso', 'Token y cuenta', 'ok', true,
      'detalle', format('%s (%s)%s', v_numero->>'display_phone_number', v_numero->>'verified_name',
                        CASE WHEN v_total > 1 THEN format('. La cuenta tiene %s números; se usa este.', v_total) ELSE '' END))
    WHEN p_numeros->'body' ? 'data' THEN jsonb_build_object('paso', 'Token y cuenta', 'ok', false,
      'detalle', 'La cuenta no tiene ningún número. Vuelve a API Setup y crea el número de prueba.')
    ELSE jsonb_build_object('paso', 'Token y cuenta', 'ok', false, 'detalle', explicar_error_de_meta(p_numeros)) END;

  v_pasos := v_pasos || CASE
    WHEN p_suscripcion->'body'->>'success' = 'true' THEN
      jsonb_build_object('paso', 'Dirección del túnel', 'ok', true, 'detalle', 'Meta aceptó la dirección.')
    ELSE jsonb_build_object('paso', 'Dirección del túnel', 'ok', false, 'detalle', explicar_error_de_meta(p_suscripcion)) END;

  v_pasos := v_pasos || CASE
    WHEN EXISTS (SELECT 1 FROM lista(p_comprobacion->'body'->'data') AS s WHERE s->>'override_callback_uri' = cfg.whatsapp_url) THEN
      jsonb_build_object('paso', 'Comprobación', 'ok', true, 'detalle', 'Los mensajes llegarán a tu n8n.')
    ELSE jsonb_build_object('paso', 'Comprobación', 'ok', false, 'detalle', 'Meta todavía no muestra la dirección nueva.') END;

  IF v_numero IS NOT NULL THEN
    UPDATE configuracion SET whatsapp_numero_id = v_numero->>'id', whatsapp_numero = v_numero->>'display_phone_number';
  END IF;
  RETURN jsonb_build_object('ok', NOT v_pasos @> '[{"ok": false}]', 'numero', v_numero->>'display_phone_number', 'pasos', v_pasos);
END $$;

-- ===========================================================================
-- Permisos
-- ===========================================================================

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  verificar_webhook(text, text),
  recibir_whatsapp(jsonb),
  datos_de_conexion(),
  guardar_conexion(jsonb, jsonb, jsonb)
TO citas_bot;
