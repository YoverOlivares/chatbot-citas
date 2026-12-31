-- Crea la base y sus dos usuarios. Se ejecuta una sola vez, como superusuario. Lo hace instalar.sh.
-- A mano: psql -v clave='...' -v zona='America/Lima' -f 00-base-y-usuarios.sql
--
-- citas_dueno: dueño de las tablas y funciones. No puede iniciar sesión.
-- citas_bot:   el que usa n8n, o el programa que lo reemplace. No puede leer ni escribir tablas:
--              solo llamar a las funciones permitidas al final de 02-funciones.sql.

\set ON_ERROR_STOP on

CREATE ROLE citas_dueno NOLOGIN;
CREATE ROLE citas_bot LOGIN PASSWORD :'clave' CONNECTION LIMIT 20;

-- Una consulta colgada no debe dejar colgado al chatbot.
ALTER ROLE citas_bot SET statement_timeout = '10s';
ALTER ROLE citas_bot SET lock_timeout = '5s';
ALTER ROLE citas_bot SET idle_in_transaction_session_timeout = '15s';

CREATE DATABASE chatbot_citas OWNER citas_dueno;
ALTER DATABASE chatbot_citas SET timezone = :'zona';  -- la hora del negocio: la toman las funciones y las vistas
REVOKE ALL ON DATABASE chatbot_citas FROM PUBLIC;
GRANT CONNECT ON DATABASE chatbot_citas TO citas_bot;
