-- Datos de la clínica ficticia: lo primero que se cambia para usar el chatbot en otro negocio.
-- prompts/otro-negocio.md tiene el resto de los pasos.

\set ON_ERROR_STOP on
SET ROLE citas_dueno;

INSERT INTO configuracion (negocio, direccion, moneda, linea_de_ayuda, palabras) VALUES (
  'Clínica Dental Quinual',
  'Jr. Demostración 123, Cajamarca',
  'S/',
  'la Línea 113, opción 5',  -- la del Perú
  -- Comienzos de palabra, en minúsculas, sin tildes y separados por "|". \M marca el final de una palabra.
  'clinica|evaluac|limpi|dent|dient|muela|encia|caries|curac|bracket|ortodon|alineador|endodon|conducto|blanque|extrac|sarro|duel|dolor|sangr|hinch|inflam|fiebre|doctor|odontolog|nin[oa]s?\M|seguro|yape|plin'
);

INSERT INTO servicios (id, nombre, descripcion, duracion_minutos, precio, precio_desde, requiere_evaluacion) VALUES
  (1, 'Evaluación dental',         'Revisión general y plan de tratamiento.',                      30,  40, false, false),
  (2, 'Limpieza dental',           'Retiro de sarro y pulido.',                                    60,  90, false, false),
  (3, 'Curación con resina',       'Para una pieza con caries. El precio depende del tamaño.',     60,  90, true,  false),
  (4, 'Blanqueamiento dental',     'Una sesión en consultorio.',                                   90, 350, false, false),
  (5, 'Evaluación de ortodoncia',  'Revisión para brackets o alineadores.',                        30,  50, false, false),
  (6, 'Extracción simple',         'Se programa después de la evaluación dental.',                 60,  80, true,  true),
  (7, 'Endodoncia',                'Tratamiento de conducto. Se programa después de la evaluación.', 90, 350, true, true);

INSERT INTO horario (dia, abre, cierra)
SELECT dia, abre, cierra
FROM generate_series(1, 5) AS dia
CROSS JOIN (VALUES (time '09:00', time '13:00'), (time '15:00', time '19:00')) AS bloque(abre, cierra)
UNION ALL
SELECT 6, time '09:00', time '13:00';

INSERT INTO dias_cerrados (fecha, motivo) VALUES
  ('2027-01-01', 'Año Nuevo'),
  ('2027-03-25', 'Jueves Santo'),
  ('2027-03-26', 'Viernes Santo'),
  ('2027-05-01', 'Día del Trabajo'),
  ('2027-06-07', 'Batalla de Arica'),
  ('2027-06-29', 'San Pedro y San Pablo'),
  ('2027-07-23', 'Día de la Fuerza Aérea'),
  ('2027-07-28', 'Fiestas Patrias'),
  ('2027-07-29', 'Fiestas Patrias'),
  ('2027-08-06', 'Batalla de Junín'),
  ('2027-08-30', 'Santa Rosa de Lima'),
  ('2027-10-08', 'Combate de Angamos'),
  ('2027-11-01', 'Todos los Santos'),
  ('2027-12-08', 'Inmaculada Concepción'),
  ('2027-12-09', 'Batalla de Ayacucho'),
  ('2027-12-25', 'Navidad');

INSERT INTO informacion (tema, contenido) VALUES
  ('Formas de pago',          'Efectivo, Yape, Plin y tarjeta. Se paga en la clínica el día de la cita. No se cobra por adelantado.'),
  ('Primera visita',          'Llegar 10 minutos antes y llevar el documento de identidad.'),
  ('Niños',                   'Se atiende a niños desde los 4 años, acompañados por un adulto.'),
  ('Cambios y cancelaciones', 'No tienen costo. Se hacen por este chat.'),
  ('Seguros',                 'Por ahora no se trabaja con seguros.'),
  ('Estacionamiento',         'La clínica no tiene estacionamiento propio.'),
  ('Emergencias',             'La clínica no atiende emergencias. Ante una, ir a emergencias del hospital más cercano.'),
  ('Fotos y archivos',        'Por este chat no se pueden ver fotos ni archivos. Una foto tampoco reemplaza la revisión.'),
  ('Exámenes de otra clínica', 'Se pueden traer radiografías y exámenes de otro lugar. El odontólogo ve si sirven el día de la evaluación.');
