-- Piezas comunes a todos los canales: Telegram, WhatsApp y un chat web, si se agrega. Se ejecuta después de 02-funciones.sql, como superusuario.
-- Se puede volver a ejecutar para actualizar las funciones sin tocar los datos.

\set ON_ERROR_STOP on
SET ROLE citas_dueno;

CREATE OR REPLACE FUNCTION lista(p jsonb) RETURNS SETOF jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT * FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p) = 'array' THEN p ELSE '[]' END);
$$;

-- ===========================================================================
-- Lo que se envía
-- ===========================================================================

CREATE OR REPLACE FUNCTION registrar_envio(p_salida_id bigint, p_externo_id text, p_error text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  v_contacto text;
  v_revision text;
BEGIN
  IF p_error IS NULL THEN
    UPDATE mensajes SET externo_id = p_externo_id WHERE id = p_salida_id AND direccion = 'salida' AND externo_id IS NULL;
    RETURN;
  END IF;
  UPDATE mensajes SET estado = 'fallido', entrega_error = left(p_error, 500)
   WHERE id = p_salida_id AND direccion = 'salida' RETURNING contacto_id, revision INTO v_contacto, v_revision;
  IF FOUND AND v_revision = 'recepcion' THEN
    PERFORM avisar_a_recepcion(v_contacto, 'No le llegó el mensaje de recepción: ' || left(p_error, 200), false, 'sistema');
  ELSIF FOUND AND p_error !~* 'blocked by the user|user is deactivated' THEN  -- si bloqueó al bot, no hay a quién atender
    PERFORM avisar_a_recepcion(v_contacto, 'No se le pudo enviar la respuesta del asistente: ' || left(p_error, 200), false, 'sistema');
  END IF;
END $$;

-- El asistente se cayó o tardó demasiado: el paciente no se queda sin respuesta.
CREATE OR REPLACE FUNCTION rescatar_turno(p_contacto text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  quien   contactos;
  v_texto text := 'Disculpe, tengo un problema técnico en este momento. Su mensaje quedó guardado y ya le avisé a recepción.';
  v_id    bigint;
BEGIN
  SELECT * INTO STRICT quien FROM contactos WHERE id = p_contacto FOR UPDATE;
  IF quien.ocupado_hasta IS NOT NULL THEN  -- alcanzó a empezar: se cierra ese turno, que lo intenta otra vez solo
    RETURN cerrar_turno(quien.id, quien.turno, NULL, true) || jsonb_build_object('contacto', quien.id);
  END IF;
  PERFORM avisar_a_recepcion(quien.id, 'El asistente se detuvo y no pudo responderle.', false, 'sistema');
  -- Ni siquiera empezó. Se disculpa una vez cada 10 minutos, no por cada mensaje.
  IF EXISTS (SELECT 1 FROM mensajes WHERE contacto_id = quien.id AND revision = 'fallo' AND creado_en > ahora() - interval '10 minutes') THEN
    RETURN NULL;
  END IF;
  INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, creado_en)
  VALUES (quien.id, 'salida', v_texto, 'enviado', quien.sesion, 'fallo', ahora()) RETURNING id INTO v_id;
  RETURN jsonb_build_object('contacto', quien.id, 'salida_id', v_id, 'respuesta', v_texto, 'pendientes', 0);
END $$;

-- Avisos que recepción todavía no recibió. Al leerlos quedan tomados: no se envían dos veces.
CREATE OR REPLACE FUNCTION avisos_para_recepcion(p_canal text) RETURNS SETOF jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg        configuracion;
  d          derivaciones;
  c          contactos;
  v_destino  jsonb;
  v_paciente text;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion;
  v_destino := CASE
    WHEN p_canal = 'whatsapp' AND cfg.whatsapp_numero_id IS NOT NULL AND cfg.whatsapp_recepcion IS NOT NULL THEN jsonb_build_object('to', cfg.whatsapp_recepcion)
    WHEN p_canal = 'telegram' AND cfg.telegram_recepcion IS NOT NULL THEN jsonb_build_object('chat_id', cfg.telegram_recepcion) END;
  IF v_destino IS NULL THEN RETURN; END IF;
  FOR d IN
    SELECT * FROM derivaciones
    WHERE avisada_en IS NULL AND atendida_en IS NULL
      AND (contacto_id LIKE p_canal || ':%' OR (p_canal = 'telegram' AND contacto_id LIKE 'web:%'))  -- los de un chat web, por Telegram
      AND creada_en > ahora() - interval '12 hours'
    ORDER BY urgente DESC, id LIMIT 5
    FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO c FROM contactos WHERE id = d.contacto_id;
    UPDATE derivaciones SET avisada_en = ahora() WHERE id = d.id;
    v_paciente := coalesce((SELECT x.paciente FROM citas x WHERE x.contacto_id = c.id ORDER BY x.id DESC LIMIT 1), c.nombre, 'sin nombre')
      || coalesce(' (@' || c.usuario_telegram || ')', CASE WHEN c.id LIKE 'web:%' THEN ' (por la web)' END, '');
    RETURN NEXT jsonb_build_object(
      'derivacion_id', d.id,
      'numero_id', cfg.whatsapp_numero_id,
      'destino', v_destino,
      'texto', CASE WHEN d.origen = 'paciente' THEN v_paciente || E' escribe:\n' || d.motivo ELSE concat_ws(E'\n',
        CASE WHEN d.urgente THEN 'URGENTE. ' ELSE '' END || format('Aviso n.º %s para recepción', d.id),
        'Paciente: ' || v_paciente,
        'Motivo: ' || d.motivo,
        CASE WHEN p_canal = 'telegram' THEN 'Para contestarle, responda a este mensaje.'
             ELSE coalesce('Escribirle: https://wa.me/' || c.telefono, 'WhatsApp no compartió su número.') END) END);
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION registrar_aviso(p_derivacion integer, p_externo_id text, p_error text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  UPDATE derivaciones SET aviso_externo_id = p_externo_id, aviso_error = left(p_error, 500) WHERE id = p_derivacion;
$$;

-- Anota un fallo de n8n. Avisa como mucho una vez cada 30 minutos, para no crear otro bucle.
CREATE OR REPLACE FUNCTION registrar_error(p_flujo text, p_nodo text, p_mensaje text, p_ejecucion text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg      configuracion;
  v_avisar boolean;
BEGIN
  SELECT * INTO STRICT cfg FROM configuracion FOR UPDATE;
  v_avisar := (cfg.telegram_recepcion IS NOT NULL OR (cfg.whatsapp_recepcion IS NOT NULL AND cfg.whatsapp_numero_id IS NOT NULL))
    AND NOT EXISTS (SELECT 1 FROM errores WHERE avisado AND creado_en > ahora() - interval '30 minutes');
  INSERT INTO errores (flujo, nodo, mensaje, ejecucion, avisado, creado_en)
  VALUES (coalesce(p_flujo, 'desconocido'), p_nodo, left(p_mensaje, 1000), p_ejecucion, v_avisar, ahora());
  RETURN jsonb_build_object(
    'avisar', v_avisar,
    'canal', CASE WHEN cfg.telegram_recepcion IS NOT NULL THEN 'telegram' ELSE 'whatsapp' END,
    'numero_id', cfg.whatsapp_numero_id,
    'destino', CASE WHEN cfg.telegram_recepcion IS NOT NULL THEN jsonb_build_object('chat_id', cfg.telegram_recepcion)
                    ELSE jsonb_build_object('to', cfg.whatsapp_recepcion) END,
    'texto', concat_ws(E'\n', 'Falló el asistente de citas.', 'Flujo: ' || p_flujo, 'Paso: ' || p_nodo,
                       'Error: ' || left(p_mensaje, 300), 'Revise la ejecución ' || p_ejecucion || ' en n8n.'));
END $$;

-- ===========================================================================
-- Lo que el asistente dice por iniciativa propia. No usa la IA.
-- ===========================================================================

-- Borra las conversaciones que cumplieron su plazo. Las citas por venir no se tocan: se quedan con su paciente.
-- Una persona se borra por completo, con sus citas pasadas, cuando lleva ese tiempo sin escribir y sin cita.
CREATE OR REPLACE FUNCTION borrar_lo_viejo() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_limite timestamptz := (SELECT ahora() - make_interval(days => dias_guardar) FROM configuracion WHERE dias_guardar > 0);
  v_viejos text[];
BEGIN
  IF v_limite IS NULL THEN RETURN 0; END IF;
  DELETE FROM mensajes WHERE creado_en < v_limite;
  DELETE FROM derivaciones WHERE creada_en < v_limite;
  DELETE FROM errores WHERE creado_en < v_limite;

  SELECT coalesce(array_agg(k.id), '{}') INTO v_viejos FROM contactos k
   WHERE coalesce(k.ultimo_mensaje_en, k.creado_en) < v_limite
     AND NOT EXISTS (SELECT 1 FROM citas c WHERE c.contacto_id = k.id AND c.estado = 'confirmada' AND c.fin >= v_limite);
  DELETE FROM citas WHERE contacto_id = ANY (v_viejos);
  DELETE FROM contactos WHERE id = ANY (v_viejos);
  RETURN cardinality(v_viejos);
END $$;

-- Recuerda una sola vez la cita que quedó a medias y avisa el día anterior a cada cita.
-- Solo de día, y nunca a quien está escribiendo, en pausa, en visto o hablando con una persona.
CREATE OR REPLACE FUNCTION seguimientos() RETURNS SETOF jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg      configuracion;
  f        record;
  v_gestos jsonb;
  v_id     bigint;
BEGIN
  PERFORM borrar_lo_viejo();
  SELECT * INTO STRICT cfg FROM configuracion;
  IF ahora()::time NOT BETWEEN time '08:00' AND time '20:30' THEN RETURN; END IF;

  FOR f IN
    WITH libres AS (
      SELECT c.* FROM contactos c
      WHERE c.ocupado_hasta IS NULL AND NOT coalesce(greatest(c.pausado_hasta, c.en_visto_hasta, c.con_recepcion_hasta, c.ignorado_hasta) > ahora(), false)
        AND 'salida' = (SELECT m.direccion FROM mensajes m WHERE m.contacto_id = c.id AND m.estado <> 'descartado' ORDER BY m.id DESC LIMIT 1)
    )
    SELECT l.id, l.sesion, 'seguimiento' AS motivo, NULL::integer AS cita,
           CASE s.accion WHEN 'cambiar' THEN 'Quedó pendiente su cambio: ' ELSE 'Quedó pendiente su cita: ' END || con_punto(s.resumen) || ' ¿Se la confirmo?' AS texto,
           ARRAY['Sí, confirmo', 'No, quiero cambiar algo'] AS botones
      FROM solicitudes s JOIN libres l ON l.id = s.contacto_id
     WHERE cfg.minutos_seguimiento > 0 AND NOT s.insistida AND s.accion <> 'cancelar' AND (l.id LIKE 'telegram:%' OR l.id LIKE 'web:%')
       AND s.creada_en <= ahora() - make_interval(mins => cfg.minutos_seguimiento)
       AND s.creada_en > ahora() - make_interval(mins => cfg.minutos_para_confirmar - 5)
    UNION ALL
    SELECT l.id, l.sesion, 'recordatorio', x.id,
           format('%s, %s. Le recuerdo su cita de %s a las %s: %s. ¿Podrá venir?', saludo(), initcap(split_part(x.paciente, ' ', 1)),
                  CASE WHEN x.inicio::date = ahora()::date THEN 'hoy' ELSE 'mañana' END, hora_texto(x.inicio::time), lower(v.nombre)),
           ARRAY['Sí, ahí estaré', 'Necesito cambiarla']
      FROM citas x JOIN libres l ON l.id = x.contacto_id JOIN servicios v ON v.id = x.servicio_id
     WHERE cfg.recordar_citas AND x.estado = 'confirmada' AND x.recordada_en IS NULL AND l.id LIKE 'telegram:%' AND ahora()::time >= time '10:00'
       AND x.inicio > ahora() + interval '2 hours' AND x.inicio::date <= ahora()::date + 1 AND x.creada_en < ahora() - interval '6 hours'
    LIMIT 20
  LOOP
    IF f.cita IS NULL THEN UPDATE solicitudes SET insistida = true WHERE contacto_id = f.id;
    ELSE UPDATE citas SET recordada_en = ahora() WHERE id = f.cita; END IF;
    v_gestos := CASE WHEN cfg.gestos AND f.cita IS NOT NULL THEN jsonb_build_object('imagen', tarjeta_cita(f.cita, 'Recordatorio de su cita')) END;
    INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, gestos, creado_en)
    VALUES (f.id, 'salida', f.texto, 'enviado', f.sesion, f.motivo, v_gestos, ahora()) RETURNING id INTO v_id;
    RETURN NEXT jsonb_strip_nulls(jsonb_build_object('accion', 'avisar', 'contacto', f.id, 'salida_id', v_id, 'aviso', f.texto, 'botones', f.botones, 'gestos', v_gestos));
  END LOOP;
END $$;

-- ===========================================================================
-- Permisos
-- ===========================================================================

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  registrar_envio(bigint, text, text),
  rescatar_turno(text),
  avisos_para_recepcion(text),
  registrar_aviso(integer, text, text),
  registrar_error(text, text, text, text),
  seguimientos()
TO citas_bot;
