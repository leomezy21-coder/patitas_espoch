Deno.serve((solicitud: Request) => {
  if (solicitud.method !== "POST") {
    return new Response(
      JSON.stringify({ error: "Metodo no permitido." }),
      {
        status: 405,
        headers: {
          "Content-Type": "application/json",
          "Cache-Control": "no-store",
        },
      },
    );
  }

  // Bloqueo deliberado hasta completar las garantias
  // de concurrencia y la autorizacion del trabajador.
  // No reservar recursos ni llamar a Cloudinary.

  return new Response(
    JSON.stringify({
      estado: "deshabilitada",
      mensaje: "La limpieza externa no esta habilitada.",
    }),
    {
      status: 503,
      headers: {
        "Content-Type": "application/json",
        "Cache-Control": "no-store",
      },
    },
  );
});
