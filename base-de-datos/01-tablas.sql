-- Tablas del chatbot. Se ejecuta dentro de la base chatbot_citas, como superusuario.

\set ON_ERROR_STOP on
SET ROLE citas_dueno;

-- ---------------------------------------------------------------------------
-- Datos del negocio: aquí se cambia lo que el asistente sabe y permite.
-- ---------------------------------------------------------------------------

CREATE TABLE configuracion (
  unica                  boolean  PRIMARY KEY DEFAULT true CHECK (unica),
  negocio                text     NOT NULL,
  direccion              text     NOT NULL,
  es_demo                boolean  NOT NULL DEFAULT true,  -- le dice a cada persona que es una demostración; con un negocio real, false
  moneda                 text     NOT NULL DEFAULT 'S/',  -- va delante de cada precio
  linea_de_ayuda         text     NOT NULL,               -- a dónde llamar si alguien dice que no quiere vivir: cambia en cada país
  palabras               text     NOT NULL DEFAULT '',    -- las propias del rubro, para saber si alguien habla del negocio

  -- Agenda
  paso_minutos           smallint NOT NULL DEFAULT 30  CHECK (paso_minutos IN (10, 15, 20, 30, 60)),
  antelacion_minutos     smallint NOT NULL DEFAULT 120 CHECK (antelacion_minutos >= 0),
  dias_maximos           smallint NOT NULL DEFAULT 60  CHECK (dias_maximos BETWEEN 1 AND 365),
  citas_por_contacto     smallint NOT NULL DEFAULT 3   CHECK (citas_por_contacto > 0),
  minutos_para_confirmar smallint NOT NULL DEFAULT 30  CHECK (minutos_para_confirmar > 0),

  -- Protección contra bucles y abuso
  turnos_por_rafaga      smallint NOT NULL DEFAULT 20  CHECK (turnos_por_rafaga > 0),   -- respuestas en pocos minutos; varios mensajes juntos valen uno
  minutos_rafaga         smallint NOT NULL DEFAULT 10  CHECK (minutos_rafaga > 0),
  mensajes_por_dia       smallint NOT NULL DEFAULT 100 CHECK (mensajes_por_dia > 0),
  mensajes_por_dia_total smallint NOT NULL DEFAULT 500 CHECK (mensajes_por_dia_total > 0),  -- respuestas de la IA entre todos en 24 horas: cuida el saldo sin que una sola cuenta lo agote
  textos_iguales         smallint NOT NULL DEFAULT 3   CHECK (textos_iguales > 1),
  minutos_pausa          smallint NOT NULL DEFAULT 60  CHECK (minutos_pausa > 0),

  -- Conversación
  horas_sesion           smallint NOT NULL DEFAULT 6   CHECK (horas_sesion > 0),
  mensajes_historial     smallint NOT NULL DEFAULT 16  CHECK (mensajes_historial >= 0),
  segundos_turno         smallint NOT NULL DEFAULT 120 CHECK (segundos_turno > 0),
  segundos_espera        smallint NOT NULL DEFAULT 3   CHECK (segundos_espera BETWEEN 0 AND 10),  -- lo normal; se acorta o alarga según lo que escribió
  desvios_maximos        smallint NOT NULL DEFAULT 3   CHECK (desvios_maximos > 0),   -- veces que puede irse por otro tema antes de quedar en visto
  horas_en_visto         smallint NOT NULL DEFAULT 6   CHECK (horas_en_visto > 0),
  respuestas_por_dia     smallint NOT NULL DEFAULT 40  CHECK (respuestas_por_dia > 0),  -- de la IA, por persona
  audios_por_dia         smallint NOT NULL DEFAULT 10  CHECK (audios_por_dia >= 0),     -- notas de voz de Telegram, por persona; 0 = no escuchar ninguna
  audios_por_dia_total   smallint NOT NULL DEFAULT 30  CHECK (audios_por_dia_total > 0),  -- entre todos: cada minuto cuesta
  segundos_audio         smallint NOT NULL DEFAULT 60  CHECK (segundos_audio BETWEEN 5 AND 600),  -- la más larga que escucha
  minutos_seguimiento    smallint NOT NULL DEFAULT 10  CHECK (minutos_seguimiento >= 0),  -- si deja una cita a medias; 0 = no insistir
  recordar_citas         boolean  NOT NULL DEFAULT true,  -- aviso el día anterior
  consultas_por_pausa    smallint NOT NULL DEFAULT 3   CHECK (consultas_por_pausa >= 0),  -- veces que la IA revisa si vuelve en serio
  faltas_maximas         smallint NOT NULL DEFAULT 4   CHECK (faltas_maximas > 0),        -- después de esto, silencio total
  horas_ignorado         smallint NOT NULL DEFAULT 24  CHECK (horas_ignorado > 0),
  gestos                 boolean  NOT NULL DEFAULT true,  -- reacciones, citas, stickers e imágenes
  dias_guardar           smallint NOT NULL DEFAULT 30  CHECK (dias_guardar >= 0),  -- después se borran las conversaciones; 0 = no borrar nunca
  reinicio               boolean  NOT NULL DEFAULT true,  -- /reiniciar, para probar; apagarlo con pacientes reales: también levanta las pausas

  -- WhatsApp. Lo completa whatsapp.sh. Las claves no van aquí: viven en las credenciales de n8n.
  whatsapp_cuenta        text CHECK (whatsapp_cuenta ~ '^\d{8,20}$'),     -- WhatsApp Business Account ID
  whatsapp_numero_id     text,                                           -- Phone number ID
  whatsapp_numero        text,                                           -- el número, como se muestra
  whatsapp_recepcion     text CHECK (whatsapp_recepcion ~ '^\d{8,15}$'),  -- a dónde llegan los avisos
  whatsapp_url           text,                                           -- dirección pública actual
  whatsapp_panel_listo   boolean NOT NULL DEFAULT false,                 -- ya se configuró el panel de Meta
  whatsapp_verificacion  text NOT NULL DEFAULT replace(gen_random_uuid()::text, '-', ''),

  -- Telegram. El token tampoco va aquí.
  telegram_usuario       text,                                           -- @ del bot
  telegram_conectado_en  timestamptz,
  telegram_recepcion     text CHECK (telegram_recepcion ~ '^-?\d+$'),     -- chat donde llegan los avisos
  telegram_codigo        text NOT NULL DEFAULT upper(left(replace(gen_random_uuid()::text, '-', ''), 8)),  -- para registrarlo
  web_conectado_en       timestamptz                                     -- un chat web, si se agrega
);

CREATE TABLE servicios (
  id                  smallint PRIMARY KEY,
  nombre              text     NOT NULL UNIQUE,
  descripcion         text     NOT NULL,
  duracion_minutos    smallint NOT NULL CHECK (duracion_minutos > 0),
  precio              numeric(8,2) NOT NULL CHECK (precio >= 0),
  precio_desde        boolean  NOT NULL DEFAULT false,  -- true: "desde ..."
  requiere_evaluacion boolean  NOT NULL DEFAULT false,  -- no se agenda directamente
  activo              boolean  NOT NULL DEFAULT true
);

-- Un bloque por fila: un día con pausa de almuerzo tiene dos filas.
CREATE TABLE horario (
  dia    smallint NOT NULL CHECK (dia BETWEEN 1 AND 7),  -- 1 = lunes, 7 = domingo
  abre   time     NOT NULL,
  cierra time     NOT NULL,
  PRIMARY KEY (dia, abre),
  CHECK (cierra > abre)
);

CREATE TABLE dias_cerrados (
  fecha  date PRIMARY KEY,
  motivo text NOT NULL
);

CREATE TABLE informacion (
  tema      text PRIMARY KEY,
  contenido text NOT NULL
);

-- ---------------------------------------------------------------------------
-- Conversaciones
-- ---------------------------------------------------------------------------

CREATE TABLE contactos (
  id                text PRIMARY KEY CHECK (id ~ '^(prueba|whatsapp|telegram|web):[A-Za-z0-9._-]{3,140}$'),
  telefono          text UNIQUE,                  -- Meta puede no mandarlo si usa nombre de usuario
  usuario_whatsapp  text UNIQUE,                  -- identificador de Meta para esta persona
  usuario_telegram  text,                         -- su @, si tiene
  nombre            text,                         -- el del perfil; no se le pasa a la IA
  sesion            integer NOT NULL DEFAULT 1,   -- cambia tras varias horas sin hablar
  turno             integer NOT NULL DEFAULT 0,
  ocupado_hasta     timestamptz,                  -- hay una respuesta en curso
  pausado_hasta     timestamptz,                  -- el asistente no responde hasta entonces
  pausa_motivo      text CHECK (pausa_motivo IN ('rafaga', 'bot', 'repite', 'dia')),  -- solo la de ráfaga se levanta escribiendo
  con_recepcion_hasta timestamptz,                -- lo atiende una persona: el asistente no interviene
  desvios           smallint NOT NULL DEFAULT 0,  -- veces seguidas que se fue por otro tema
  en_visto_hasta    timestamptz,                  -- solo se le responde si habla de la clínica
  visto_avisado_en  timestamptz,                  -- cuándo se le dijo que ya no se le respondería
  silencio_desde    timestamptz,                  -- cuándo empezó la pausa o el visto
  consultas_vuelta  smallint NOT NULL DEFAULT 0,  -- veces que la IA ya revisó si vuelve en serio, en este silencio
  volvio_en         timestamptz,                  -- cuándo se le levantó la última pausa por ráfaga
  faltas            smallint NOT NULL DEFAULT 0,  -- señales de que solo molesta; una cita registrada las borra
  reiniciado_en     timestamptz,                  -- cuándo usó /reiniciar
  ignorado_hasta    timestamptz,                  -- silencio total, salvo una emergencia
  repensado         smallint NOT NULL DEFAULT 0,  -- respuestas descartadas porque llegó algo más
  ultimo_mensaje_en timestamptz,
  creado_en         timestamptz NOT NULL
);

CREATE TABLE mensajes (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  contacto_id text NOT NULL REFERENCES contactos ON DELETE CASCADE,
  externo_id  text UNIQUE,                        -- id del mensaje en su canal: evita procesar dos veces
  direccion   text NOT NULL CHECK (direccion IN ('entrada', 'salida')),
  tipo        text NOT NULL DEFAULT 'text',
  texto       text NOT NULL,
  estado      text NOT NULL CHECK (estado IN ('escuchando', 'pendiente', 'atendido', 'descartado', 'enviado', 'fallido')),
  entrega_error text,                             -- por qué no le llegó al paciente
  sesion      integer NOT NULL,
  turno       integer,
  revision    text,                               -- por qué el sistema cambió o escribió el texto
  responde_a  text,                               -- el mensaje que citó, si respondió a uno
  enviado_en  timestamptz,                        -- cuándo lo escribió; creado_en es cuándo llegó aquí
  listo_en    timestamptz,                        -- hasta cuándo conviene esperar por si sigue escribiendo
  audio       jsonb,                              -- nota de voz: su archivo en Telegram y cuánto dura. El sonido no se guarda
  gestos      jsonb,                              -- reacción, cita, sticker o imagen que lo acompañó
  creado_en   timestamptz NOT NULL
);

CREATE INDEX mensajes_por_contacto ON mensajes (contacto_id, id DESC);
CREATE INDEX mensajes_recientes ON mensajes (creado_en) WHERE direccion = 'entrada';

-- Garantía de la base: una sola respuesta por turno.
CREATE UNIQUE INDEX mensajes_una_respuesta_por_turno
  ON mensajes (contacto_id, turno) WHERE direccion = 'salida' AND turno IS NOT NULL;

CREATE TABLE derivaciones (
  id          integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  contacto_id text NOT NULL REFERENCES contactos ON DELETE CASCADE,
  motivo      text NOT NULL,
  urgente     boolean NOT NULL DEFAULT false,
  origen      text NOT NULL CHECK (origen IN ('asistente', 'sistema', 'paciente')),
  creada_en   timestamptz NOT NULL,
  atendida_en timestamptz,
  avisada_en       timestamptz,                   -- cuándo se envió el aviso a recepción
  aviso_externo_id text UNIQUE,
  aviso_error      text
);

CREATE INDEX derivaciones_por_atender ON derivaciones (creada_en) WHERE atendida_en IS NULL;

-- Fallos de los flujos de n8n.
CREATE TABLE errores (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  flujo      text NOT NULL,
  nodo       text,
  mensaje    text,
  ejecucion  text,
  avisado    boolean NOT NULL,
  creado_en  timestamptz NOT NULL
);

-- ---------------------------------------------------------------------------
-- Citas
-- ---------------------------------------------------------------------------

CREATE TABLE citas (
  id          integer GENERATED ALWAYS AS IDENTITY (START WITH 1001) PRIMARY KEY,
  contacto_id text NOT NULL REFERENCES contactos,
  servicio_id smallint NOT NULL REFERENCES servicios,
  paciente    text NOT NULL CHECK (length(paciente) BETWEEN 3 AND 80),
  inicio      timestamptz NOT NULL,
  fin         timestamptz NOT NULL,
  estado      text NOT NULL DEFAULT 'confirmada' CHECK (estado IN ('confirmada', 'cancelada')),
  creada_en   timestamptz NOT NULL,
  cambiada_en timestamptz,
  recordada_en timestamptz,
  asistencia_en timestamptz,                    -- cuándo contestó que sí vendrá
  CHECK (fin > inicio),
  -- Garantía de la base: dos citas confirmadas nunca se cruzan.
  CONSTRAINT citas_sin_cruces
    EXCLUDE USING gist (tstzrange(inicio, fin) WITH &&) WHERE (estado = 'confirmada')
);

CREATE INDEX citas_por_contacto ON citas (contacto_id, inicio);

-- Lo que el paciente todavía tiene que confirmar. Solo una solicitud por contacto.
CREATE TABLE solicitudes (
  contacto_id text PRIMARY KEY REFERENCES contactos ON DELETE CASCADE,
  accion      text NOT NULL CHECK (accion IN ('agendar', 'cambiar', 'cancelar')),
  cita_id     integer REFERENCES citas ON DELETE CASCADE,
  servicio_id smallint REFERENCES servicios,
  paciente    text,
  inicio      timestamptz,
  resumen     text NOT NULL,
  turno       integer NOT NULL,           -- turno en que se preparó
  insistida   boolean NOT NULL DEFAULT false,  -- ya se le recordó que falta confirmar
  creada_en   timestamptz NOT NULL
);

-- Registro de lo que de verdad se hizo. Nunca se modifica.
CREATE TABLE acciones (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  contacto_id  text NOT NULL REFERENCES contactos ON DELETE CASCADE,
  turno        integer NOT NULL,
  accion       text NOT NULL CHECK (accion IN ('agendar', 'cambiar', 'cancelar')),
  cita_id      integer NOT NULL REFERENCES citas ON DELETE CASCADE,
  inicio       timestamptz NOT NULL,
  confirmacion text NOT NULL,             -- texto oficial que recibe el paciente
  creada_en    timestamptz NOT NULL
);

CREATE INDEX acciones_por_turno ON acciones (contacto_id, turno);

-- ---------------------------------------------------------------------------
-- Vistas para las personas de recepción
-- ---------------------------------------------------------------------------

CREATE VIEW agenda AS
SELECT c.id AS cita,
       c.inicio::date AS fecha,
       to_char(c.inicio, 'HH24:MI') AS desde,
       to_char(c.fin, 'HH24:MI') AS hasta,
       s.nombre AS servicio,
       c.paciente,
       c.contacto_id AS contacto,
       CASE WHEN c.asistencia_en IS NOT NULL THEN 'sí' WHEN c.recordada_en IS NOT NULL THEN 'sin respuesta' ELSE '' END AS dijo_que_viene
FROM citas c
JOIN servicios s ON s.id = c.servicio_id
WHERE c.estado = 'confirmada' AND c.fin > now()
ORDER BY c.inicio;

CREATE VIEW por_atender AS
SELECT d.id,
       to_char(d.creada_en, 'YYYY-MM-DD HH24:MI') AS recibida,
       d.urgente,
       d.motivo,
       d.contacto_id AS contacto,
       c.nombre
FROM derivaciones d
JOIN contactos c ON c.id = d.contacto_id
WHERE d.atendida_en IS NULL
ORDER BY d.urgente DESC, d.creada_en;
