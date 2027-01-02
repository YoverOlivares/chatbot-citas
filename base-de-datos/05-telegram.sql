-- Conexión con Telegram, y con un chat web que use el mismo formato (docs/canales.md).
-- Se ejecuta después de 03-canales.sql, como superusuario.
-- Se puede volver a ejecutar para actualizar las funciones sin tocar los datos.

\set ON_ERROR_STOP on
SET ROLE citas_dueno;

-- Recibe una novedad de Telegram y devuelve una fila por cada mensaje que hay que enviar o responder.
CREATE OR REPLACE FUNCTION recibir_telegram(p jsonb) RETURNS SETOF jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  cfg        configuracion;
  quien      contactos;
  m          jsonb := coalesce(p->'message', p->'edited_message');
  v_chat     text := m->'chat'->>'id';
  v_canal    text := CASE WHEN v_chat ~ '^-?\d+$' THEN 'telegram' ELSE 'web' END;  -- los de Telegram siempre son números
  v_contacto text := v_canal || ':' || v_chat;
  v_externo  text := concat_ws(':', 'tg', v_chat, m->>'message_id');
  v_texto    text := coalesce(m->>'text', '(Envió un archivo que no puedes ver.) ' || (m->>'caption'), m->'sticker'->>'emoji');  -- un sticker vale por su emoji
  v_salida   bigint;
  r          jsonb;
BEGIN
  -- El nodo avisa cada vez que se conecta. Si hubo un corte, retoma a quien se quedó esperando.
  IF p ? 'conectado' THEN
    IF p->'conectado'->>'username' = 'web' THEN
      v_canal := 'web';
      UPDATE configuracion SET web_conectado_en = now();
    ELSE
      v_canal := 'telegram';
      UPDATE configuracion SET telegram_usuario = p->'conectado'->>'username', telegram_conectado_en = now();
      RETURN QUERY SELECT escuchar(x.id) FROM mensajes x WHERE x.estado = 'escuchando' AND x.contacto_id LIKE 'telegram:%' AND x.creado_en > ahora() - interval '12 hours' ORDER BY x.id;
    END IF;
    RETURN QUERY
      SELECT jsonb_build_object('accion', 'atender', 'contacto', c.id, 'mensaje_id', max(x.id),
               'espera', greatest(0, ceil(extract(epoch FROM c.ocupado_hasta - ahora()))::integer + 1))
      FROM contactos c JOIN mensajes x ON x.contacto_id = c.id
      WHERE c.id LIKE v_canal || ':%' AND x.direccion = 'entrada' AND x.creado_en > ahora() - interval '12 hours'
        AND (x.estado = 'pendiente' OR (c.ocupado_hasta IS NOT NULL AND x.turno = c.turno))
      GROUP BY c.id ORDER BY c.ocupado_hasta DESC NULLS LAST;
    RETURN;
  END IF;
  IF v_chat IS NULL THEN RETURN; END IF;

  -- Telegram le cambia el número a un grupo cuando lo convierte en supergrupo.
  UPDATE configuracion SET telegram_recepcion = m->>'migrate_to_chat_id' WHERE telegram_recepcion = v_chat AND m ? 'migrate_to_chat_id';

  -- Nunca conversa con otros bots: así empiezan los bucles.
  IF (m->'from'->>'is_bot')::boolean THEN RETURN; END IF;
  SELECT * INTO STRICT cfg FROM configuracion;

  -- "/recepcion CÓDIGO" elige el chat o grupo donde llegan los avisos. El código sirve una vez: quien lo vio en el grupo no puede llevárselos después.
  IF v_canal = 'telegram' AND v_texto ~* '^/recepcion(@\w+)?\s' AND upper(btrim(regexp_replace(v_texto, '^/recepcion(@\w+)?', '', 'i'))) = cfg.telegram_codigo THEN
    UPDATE configuracion SET telegram_recepcion = v_chat, telegram_codigo = DEFAULT;
    RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', v_contacto,
      'aviso', 'Listo. Los avisos para recepción llegarán a este chat. Para contestarle a un paciente, responda al aviso.');
    RETURN;
  END IF;

  -- Recepción respondió a un aviso: su mensaje va al paciente y desde ahí conversan ellos.
  IF v_chat = cfg.telegram_recepcion THEN
    SELECT c.* INTO quien FROM derivaciones d JOIN contactos c ON c.id = d.contacto_id
     WHERE d.aviso_externo_id = concat_ws(':', 'tg', v_chat, m->'reply_to_message'->>'message_id');
    IF FOUND THEN
      IF v_texto IS NULL THEN
        RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', v_contacto, 'aviso', 'Solo puedo pasarle mensajes de texto.');
        RETURN;
      END IF;
      INSERT INTO mensajes (contacto_id, externo_id, direccion, texto, estado, sesion, revision, creado_en)
      VALUES (quien.id, 'recepcion:' || v_externo, 'salida', 'Recepción: ' || left(v_texto, 3900), 'enviado', quien.sesion, 'recepcion', ahora())
      ON CONFLICT (externo_id) DO NOTHING RETURNING id INTO v_salida;
      IF v_salida IS NULL THEN RETURN; END IF;  -- ya se había pasado
      UPDATE derivaciones SET atendida_en = ahora() WHERE contacto_id = quien.id AND atendida_en IS NULL AND avisada_en IS NOT NULL;
      RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', quien.id, 'salida_id', v_salida, 'aviso', 'Recepción: ' || left(v_texto, 3900));
      IF quien.id <> v_contacto THEN  -- salvo que uno mismo esté haciendo de paciente y de recepción
        UPDATE contactos SET con_recepcion_hasta = ahora() + interval '30 minutes', pausado_hasta = NULL, pausa_motivo = NULL, en_visto_hasta = NULL,
               ignorado_hasta = NULL, consultas_vuelta = 0, faltas = 0, desvios = 0 WHERE id = quien.id;
        IF quien.con_recepcion_hasta IS NULL OR quien.con_recepcion_hasta <= ahora() THEN
          RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', v_contacto,
            'aviso', 'Se lo paso al paciente. Lo que conteste llegará aquí: para seguir, responda a cada mensaje suyo. El asistente vuelve cuando pasen 30 minutos sin que usted le escriba.');
        END IF;
      END IF;
      RETURN;
    END IF;
  END IF;

  -- En grupos no conversa. Solo avisa si recepción respondió a un mensaje que no era de un paciente.
  IF m->'chat'->>'type' IS DISTINCT FROM 'private' THEN
    IF v_chat = cfg.telegram_recepcion AND (m->'reply_to_message'->'from'->>'is_bot')::boolean THEN
      RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', v_contacto,
        'aviso', 'Eso no le llegó a ningún paciente. Responda al aviso o al mensaje del paciente.');
    END IF;
    RETURN;
  END IF;

  -- Corrigió un mensaje. Si aún no se le respondió, vale la corrección; si ya, cuenta como uno nuevo.
  IF p ? 'edited_message' THEN
    UPDATE mensajes SET texto = limpiar_entrada(v_texto) WHERE externo_id = v_externo AND estado = 'pendiente' AND tipo = 'text';
    IF FOUND OR NOT EXISTS (SELECT 1 FROM mensajes WHERE externo_id = v_externo AND estado = 'atendido' AND tipo = 'text'
                             AND texto <> limpiar_entrada(v_texto) AND creado_en > ahora() - interval '10 minutes') THEN RETURN; END IF;
    v_externo := v_externo || ':' || (m->>'edit_date');
    v_texto := 'Corrijo: ' || v_texto;
  END IF;

  -- "/reiniciar" es para probar: olvida la conversación, las pausas y las faltas. Conserva las citas y los topes del día.
  IF cfg.reinicio AND v_texto ~* '^/reiniciar(@\w+)?\s*$' THEN
    UPDATE contactos SET sesion = sesion + 1, reiniciado_en = ahora(), ultimo_mensaje_en = ahora(), con_recepcion_hasta = NULL,
           pausado_hasta = CASE WHEN pausa_motivo = 'dia' THEN pausado_hasta END, pausa_motivo = CASE WHEN pausa_motivo = 'dia' THEN 'dia' END,
           en_visto_hasta = NULL, visto_avisado_en = NULL, ignorado_hasta = NULL, silencio_desde = NULL, volvio_en = NULL,
           consultas_vuelta = 0, desvios = 0, faltas = 0, repensado = 0
     WHERE id = v_contacto RETURNING * INTO quien;
    DELETE FROM solicitudes WHERE contacto_id = v_contacto;
    UPDATE mensajes SET estado = 'descartado', revision = 'reinicio' WHERE contacto_id = v_contacto AND estado IN ('pendiente', 'escuchando');
    UPDATE derivaciones SET atendida_en = ahora() WHERE contacto_id = v_contacto AND atendida_en IS NULL;
    RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', v_contacto, 'aviso', CASE
      WHEN quien.pausado_hasta > ahora() OR cfg.respuestas_por_dia <= (SELECT count(*) FROM mensajes WHERE contacto_id = v_contacto AND direccion = 'salida' AND turno IS NOT NULL AND creado_en > ahora() - interval '24 hours')
      THEN 'Conversación reiniciada, pero hoy ya llegó al tope diario de mensajes: no podré responderle hasta que pase.'
      ELSE 'Conversación reiniciada. Escríbame como si fuera la primera vez.' END);
    RETURN;
  END IF;

  -- "/start" empieza de cero. Cualquier otro comando se lee como texto.
  IF v_texto ~ '^/start\M' AND NOT EXISTS (SELECT 1 FROM mensajes WHERE externo_id = v_externo) THEN
    UPDATE contactos SET sesion = sesion + 1, con_recepcion_hasta = NULL WHERE id = v_contacto;
    DELETE FROM solicitudes WHERE contacto_id = v_contacto;
    v_texto := 'Hola';
  ELSE
    v_texto := regexp_replace(v_texto, '^/(\w+)(@\w+)?', '\1');
  END IF;

  r := recibir_mensaje(
    v_contacto, concat_ws(' ', m->'from'->>'first_name', m->'from'->>'last_name'), v_externo,
    CASE WHEN v_texto IS NOT NULL THEN 'text' WHEN m ?| ARRAY['voice', 'audio'] THEN 'audio' WHEN m ? 'photo' THEN 'image'
         WHEN m ?| ARRAY['video', 'video_note', 'animation'] THEN 'video' WHEN m ? 'document' THEN 'document'
         WHEN m ? 'location' THEN 'location' WHEN m ? 'contact' THEN 'contacts' ELSE 'otro' END,
    v_texto,
    CASE WHEN m->'voice' ? 'file_id' THEN jsonb_build_object('archivo', m->'voice'->>'file_id', 'segundos', coalesce((m->'voice'->>'duration')::numeric, 0)) END);
  UPDATE contactos SET usuario_telegram = m->'from'->>'username' WHERE id = v_contacto RETURNING * INTO quien;
  UPDATE mensajes SET
    responde_a = left(m->'reply_to_message'->>'text', 200),
    enviado_en = CASE WHEN to_timestamp((m->>'date')::double precision) > ahora() - interval '2 days' THEN to_timestamp((m->>'date')::double precision) END
   WHERE externo_id = v_externo;

  IF r->>'accion' = 'atender' AND quien.con_recepcion_hasta > ahora() THEN
    -- Lo está atendiendo una persona: el asistente no interviene, solo le pasa el mensaje.
    UPDATE mensajes SET estado = 'atendido', revision = 'recepcion' WHERE id = (r->>'mensaje_id')::bigint RETURNING texto INTO v_texto;
    INSERT INTO derivaciones (contacto_id, motivo, origen, creada_en) VALUES (v_contacto, v_texto, 'paciente', ahora());
  ELSIF r->>'accion' <> 'ignorar' THEN
    RETURN NEXT r || jsonb_build_object('contacto', v_contacto);
  END IF;
END $$;

-- Una nota de voz ya pasada a texto. Desde aquí es un mensaje como cualquier otro.
CREATE OR REPLACE FUNCTION recibir_audio(p_mensaje_id bigint, p_texto text, p_error text, p_ejecucion text) RETURNS SETOF jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET timezone FROM CURRENT AS $$
DECLARE
  quien    contactos;
  v_msj    mensajes;
  v_texto  text := limpiar_entrada(p_texto);
  v_motivo text;
  v_espera numeric;
  v_id     bigint;
  e        jsonb;
BEGIN
  SELECT c.* INTO quien FROM contactos c JOIN mensajes m ON m.contacto_id = c.id WHERE m.id = p_mensaje_id FOR UPDATE OF c;
  SELECT * INTO v_msj FROM mensajes WHERE id = p_mensaje_id AND estado = 'escuchando';
  IF NOT FOUND THEN RETURN; END IF;  -- reinició el chat, o ya se había anotado

  IF p_error IS NULL AND v_texto ~ '[[:alnum:]]' THEN
    IF silencio(quien) IS NOT NULL THEN  -- quedó en pausa o en visto mientras se escuchaba
      IF es_emergencia(v_texto) THEN
        UPDATE mensajes SET texto = v_texto, estado = 'atendido', revision = 'emergencia' WHERE id = v_msj.id;
        e := responder_emergencia(quien.id, quien.sesion, v_texto);
        IF e->>'accion' <> 'ignorar' THEN RETURN NEXT e || jsonb_build_object('contacto', quien.id); END IF;
      ELSE
        UPDATE mensajes SET texto = v_texto, estado = 'descartado', revision = 'visto' WHERE id = v_msj.id;
      END IF;
      RETURN;
    ELSIF quien.con_recepcion_hasta > ahora() THEN  -- lo atiende una persona: se le pasa lo que dijo
      UPDATE mensajes SET texto = v_texto, estado = 'atendido', revision = 'recepcion' WHERE id = v_msj.id;
      INSERT INTO derivaciones (contacto_id, motivo, origen, creada_en) VALUES (quien.id, '(Nota de voz) ' || v_texto, 'paciente', ahora());
      RETURN;
    END IF;
    UPDATE mensajes SET texto = v_texto, estado = 'pendiente' WHERE id = v_msj.id;
  ELSE
    v_motivo := CASE WHEN p_error = 'largo' THEN 'audio_largo' WHEN p_error IS NULL THEN 'audio_confuso' ELSE 'audio_fallo' END;
    UPDATE mensajes SET estado = 'descartado', revision = v_motivo WHERE id = v_msj.id;
    IF v_motivo = 'audio_fallo' THEN
      e := registrar_error('Citas · Telegram', 'Escuchar nota de voz', p_error, p_ejecucion);
      IF (e->>'avisar')::boolean AND e->>'canal' = 'telegram' THEN
        RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', 'telegram:' || (e->'destino'->>'chat_id'), 'aviso', e->>'texto');
      END IF;
    END IF;
    -- Si fallan varias seguidas, basta con decirlo una vez.
    IF silencio(quien) IS NULL AND NOT EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.direccion = 'salida' AND m.revision = v_motivo AND m.creado_en > ahora() - interval '1 minute') THEN
      INSERT INTO mensajes (contacto_id, direccion, texto, estado, sesion, revision, creado_en)
      VALUES (quien.id, 'salida', aviso_de_audio(v_motivo), 'enviado', quien.sesion, v_motivo, ahora()) RETURNING id INTO v_id;
      RETURN NEXT jsonb_build_object('accion', 'avisar', 'contacto', quien.id, 'aviso', aviso_de_audio(v_motivo), 'salida_id', v_id);
    END IF;
  END IF;

  -- Se contesta junto con lo que haya escrito mientras tanto. Si falta oír otra nota, contesta quien la escuche.
  SELECT max(m.id) INTO v_id FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'pendiente';
  IF v_id IS NULL OR EXISTS (SELECT 1 FROM mensajes m WHERE m.contacto_id = quien.id AND m.estado = 'escuchando' AND m.listo_en > ahora()) THEN RETURN; END IF;
  -- Lo que tardó en escucharse ya cuenta como espera.
  v_espera := greatest(0.3, segundos_de_espera(quien.id, v_texto) - extract(epoch FROM ahora() - v_msj.creado_en));
  UPDATE mensajes SET listo_en = ahora() + make_interval(secs => v_espera::double precision) WHERE id = v_msj.id;
  RETURN NEXT jsonb_build_object('accion', 'atender', 'contacto', quien.id, 'mensaje_id', v_id, 'espera', round(v_espera, 1), 'callado', es_cortesia(v_texto));
END $$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
GRANT EXECUTE ON FUNCTION recibir_telegram(jsonb), recibir_audio(bigint, text, text, text) TO citas_bot;
