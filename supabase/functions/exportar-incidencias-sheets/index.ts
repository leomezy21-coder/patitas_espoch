const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-retry-count, traceparent, tracestate, baggage",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const responder = (estado: number, datos: object) =>
  new Response(JSON.stringify(datos), {
    status: estado,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store", ...corsHeaders,
    },
  });

function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

const codificar = (datos: object) =>
  base64url(new TextEncoder().encode(JSON.stringify(datos)));

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: corsHeaders,
    });
  }
  if (req.method !== "POST") {
    return responder(405, { error: "Metodo no permitido" });
  }

  const autorizacion = req.headers.get("Authorization");

  if (!autorizacion?.startsWith("Bearer ")) {
    return responder(401, { error: "Sesion requerida" });
  }

  let etapa = "autenticacion";

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anon = Deno.env.get("SUPABASE_ANON_KEY");

    if (!url || !anon) {
      return responder(503, { error: "Configuracion incompleta" });
    }

    const headers = {
      apikey: anon,
      Authorization: autorizacion,
      "Content-Type": "application/json",
    };

    const usuario = await fetch(`${url}/auth/v1/user`, {
      headers,
      signal: AbortSignal.timeout(12000),
    });

    if (!usuario.ok) {
      return responder(401, { error: "Sesion invalida" });
    }

    const identidad = await usuario.json();

    etapa = "verificacion_rol";

    const consulta = await fetch(
      `${url}/rest/v1/rpc/obtener_mis_roles_asignados`,
      {
        method: "POST",
        headers,
        body: "{}",
        signal: AbortSignal.timeout(12000),
      },
    );

    if (!consulta.ok) {
      return responder(403, { error: "Acceso restringido" });
    }

    const roles = await consulta.json();

    if (
      roles.id_usuario !== identidad.id ||
      roles.id_rol !== 3 ||
      !Array.isArray(roles.roles_asignados) ||
      !roles.roles_asignados.some(
        (r: { id_rol: number }) => r.id_rol === 3
      )
    ) {
      return responder(403, {
        error: "Se requiere el rol administrador activo",
      });
    }

    etapa = "credenciales_google";

    const secreto = Deno.env.get(
      "GOOGLE_SHEETS_SERVICE_ACCOUNT_JSON"
    );

    const spreadsheetId = Deno.env.get(
      "GOOGLE_SHEETS_SPREADSHEET_ID"
    );

    if (!secreto || !spreadsheetId) {
      return responder(503, {
        error: "Credenciales de Google Sheets incompletas",
      });
    }

    const cuenta = JSON.parse(secreto);

    const pem = cuenta.private_key
      .replace(/-----BEGIN PRIVATE KEY-----/g, "")
      .replace(/-----END PRIVATE KEY-----/g, "")
      .replace(/\s/g, "");

    const clave = await crypto.subtle.importKey(
      "pkcs8",
      Uint8Array.from(atob(pem), c => c.charCodeAt(0)),
      {
        name: "RSASSA-PKCS1-v1_5",
        hash: "SHA-256",
      },
      false,
      ["sign"],
    );

    const ahora = Math.floor(Date.now() / 1000);

    const jwt = [
      codificar({ alg: "RS256", typ: "JWT" }),
      codificar({
        iss: cuenta.client_email,
        scope: "https://www.googleapis.com/auth/spreadsheets",
        aud: "https://oauth2.googleapis.com/token",
        iat: ahora,
        exp: ahora + 3600,
      }),
    ].join(".");

    const firma = await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      clave,
      new TextEncoder().encode(jwt),
    );

    etapa = "oauth_google";

    const token = await fetch(
      "https://oauth2.googleapis.com/token",
      {
        method: "POST",
        body: new URLSearchParams({
          grant_type:
            "urn:ietf:params:oauth:grant-type:jwt-bearer",
          assertion:
            jwt + "." + base64url(new Uint8Array(firma)),
        }),
        signal: AbortSignal.timeout(15000),
      },
    );

    if (!token.ok) {
      return responder(502, {
        error: "Google rechazo la autenticacion",
        codigo: token.status,
      });
    }

    const acceso = await token.json();

    etapa = "consulta_sheets";

    const hoja = await fetch(
      `https://sheets.googleapis.com/v4/spreadsheets/${
        encodeURIComponent(spreadsheetId)
      }?fields=properties(title),sheets(properties(title))`,
      {
        headers: {
          Authorization: `Bearer ${acceso.access_token}`,
        },
        signal: AbortSignal.timeout(15000),
      },
    );

    if (!hoja.ok) {
      return responder(502, {
        error: "No se pudo consultar Google Sheets",
        codigo: hoja.status,
      });
    }

    const datos = await hoja.json();

    const peticion = await req.json().catch(() => null);

    if (!peticion || typeof peticion !== "object") {
      return responder(400, { error: "Solicitud invalida" });
    }

    if (peticion.accion === "exportar") {
      etapa = "consultar_incidencias";

      const resumen = await fetch(
        `${url}/rest/v1/rpc/obtener_resumen_incidencias_sheets`,
        {
          method: "POST",
          headers,
          body: "{}",
          signal: AbortSignal.timeout(15000),
        },
      );

      if (!resumen.ok) {
        return responder(
          resumen.status === 403 ? 403 : 502,
          { error: "No se pudieron consultar las incidencias" },
        );
      }

      const incidencias = await resumen.json();

      if (!Array.isArray(incidencias)) {
        return responder(502, { error: "Resumen invalido" });
      }

      const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
      const ids = new Set<string>();

      const tipos: Record<string, string> = {
        herido: "Animal herido",
        desorientado: "Animal desorientado",
        fuera_zona: "Fuera de su zona habitual",
        atencion: "Situacion de atencion o cuidado",
        comportamiento: "Comportamiento",
      };

      const estados: Record<string, string> = {
        reportada: "Reportada",
        en_atencion: "En atencion",
        resuelta: "Resuelta",
      };

      const encabezados = [
        "ID de incidencia", "Animal", "Tipo de incidencia",
        "Zona", "Fecha de reporte", "Estado",
      ];

      const filas: string[][] = [encabezados];

      for (const i of incidencias) {
        if (
          !i || !uuid.test(i.id) ||
          ids.has(i.id) ||
          !Object.hasOwn(tipos, i.tipo) ||
          !Object.hasOwn(estados, i.estado)
        ) {
          return responder(502, {
            error: "Incidencias con datos invalidos",
          });
        }

        ids.add(i.id);

        filas.push([
          i.id,
          String(i.animal ?? ""),
          tipos[i.tipo],
          String(i.zona ?? ""),
          String(i.fecha ?? ""),
          estados[i.estado],
        ]);
      }

      etapa = "revisar_hoja";

      const base = `https://sheets.googleapis.com/v4/spreadsheets/${encodeURIComponent(spreadsheetId)}/values/`;

      const headersGoogle = {
        Authorization: `Bearer ${acceso.access_token}`,
        "Content-Type": "application/json",
      };

      const rangoLectura = encodeURIComponent("Incidencias!A:F");

      const lectura = await fetch(
        base + rangoLectura + "?valueRenderOption=FORMULA",
        {
          headers: headersGoogle,
          signal: AbortSignal.timeout(15000),
        },
      );

      if (!lectura.ok) {
        return responder(502, {
          error: "No se pudo leer la hoja",
          codigo: lectura.status,
        });
      }

      const anteriores = (await lectura.json()).values ?? [];

      const normalizar = (v: unknown) =>
        String(v ?? "").trim().toLowerCase()
          .normalize("NFD").replace(/[\u0300-\u036f]/g, "");

      const aceptados = [
        ["id", "id de incidencia", "identificador", "id incidencia"],
        ["animal"],
        ["tipo", "tipo de incidencia"],
        ["zona"],
        ["fecha", "fecha de reporte"],
        ["estado"],
      ];

      if (
        anteriores.length > 0 &&
        !aceptados.every(
          (opciones, i) =>
            opciones.includes(normalizar(anteriores[0][i]))
        )
      ) {
        return responder(409, {
          error: "Encabezados incompatibles. Hoja protegida.",
        });
      }

      for (const fila of anteriores.slice(1)) {
        if (fila.every((v: unknown) => String(v ?? "").trim() === "")) {
          continue;
        }
        if (fila[0] !== "PRUEBA-I05" && !uuid.test(String(fila[0]))) {
          return responder(409, {
            error: "Existen datos ajenos al reporte. Hoja protegida.",
          });
        }
      }

      etapa = "exportar_incidencias";

      const cantidad = filas.length - 1;

      // Limpiar filas anteriores sobrantes en la misma escritura.
      while (filas.length < anteriores.length) {
        filas.push(["", "", "", "", "", ""]);
      }

      const rango = encodeURIComponent(
        `Incidencias!A1:F${filas.length}`,
      );

      const escritura = await fetch(
        base + rango + "?valueInputOption=RAW",
        {
          method: "PUT",
          headers: headersGoogle,
          body: JSON.stringify({ values: filas }),
          signal: AbortSignal.timeout(15000),
        },
      );

      if (!escritura.ok) {
        return responder(502, {
          error: "No se pudo exportar",
          codigo: escritura.status,
        });
      }

      etapa = "verificar_exportacion";

      const verificacion = await fetch(
        base + rangoLectura + "?valueRenderOption=UNFORMATTED_VALUE",
        {
          headers: headersGoogle,
          signal: AbortSignal.timeout(15000),
        },
      );

      if (!verificacion.ok) {
        return responder(502, {
          error: "Exportacion enviada, verificacion pendiente",
        });
      }

      const guardadas = (await verificacion.json()).values ?? [];

      const correctas =
        guardadas.length === cantidad + 1 &&
        guardadas.every((fila: unknown[], i: number) =>
          filas[i].every(
            (valor, j) => String(fila[j] ?? "") === valor
          )
        );

      return responder(correctas ? 200 : 409, {
        exito: correctas,
        exportadas: cantidad,
        verificadas: correctas,
        registros_unicos: ids.size,
        duplicados: false,
        documento: datos.properties.title,
        pestana: "Incidencias",
      });
    }

    if (peticion.accion !== undefined && peticion.accion !== "conexion") {
      return responder(400, { error: "Accion no permitida" });
    }

    return responder(200, {
      exito: true,
      mensaje: "Conexion con Google Sheets correcta",
      documento: datos.properties.title,
      pestanas: datos.sheets.map(
        (s: { properties: { title: string } }) => s.properties.title
      ),
    });
  } catch {
    return responder(500, {
      error: "No se pudo completar la conexion",
      etapa,
    });
  }
});



