CREATE TRIGGER crear_perfil_al_registrar_usuario
AFTER INSERT ON auth.users
FOR EACH ROW
EXECUTE FUNCTION privado.crear_perfil_usuario();

SELECT cron.schedule(
    'patitas-gemini-recuperar-abandonados',
    '*/5 * * * *',
    'SELECT privado.recuperar_analisis_gemini_abandonados();'
);

SELECT cron.schedule(
    'patitas-telegram-recuperar-abandonados',
    '*/5 * * * *',
    'SELECT privado.recuperar_avisos_telegram_abandonados();'
);

SELECT cron.schedule(
    'patitas-fcm-recuperar-abandonados',
    '*/5 * * * *',
    'SELECT privado.recuperar_reclamaciones_fcm();'
);