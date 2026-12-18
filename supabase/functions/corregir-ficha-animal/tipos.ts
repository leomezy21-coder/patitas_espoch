export type Especie = "Perro" | "Gato";

export type Sexo =
  | "Macho"
  | "Hembra"
  | "No identificado";

export type EstadoCorreccion =
  | "pendiente"
  | "procesando"
  | "fotografia_subida"
  | "completada"
  | "fallida"
  | "cancelada"
  | "ocupada";

export interface DatosCorreccion {
  nombre: string;
  especie: Especie;
  raza: string | null;
  sexo: Sexo;
  caracteristicas_fisicas: string | null;
  observaciones: string | null;
}

export interface SolicitudCorreccion {
  id_solicitud: string;
  id_animal: string;
  version_esperada: number;
  corregir_datos: boolean;
  corregir_fotografia: boolean;
  datos: DatosCorreccion | null;
  motivo: string;
}

export interface FotografiaValidada {
  bytes: Uint8Array<ArrayBuffer>;
  tipo_mime: string;
  huella: string;
}

export interface SolicitudValidada {
  solicitud: SolicitudCorreccion;
  fotografia: FotografiaValidada | null;
}

export interface ReferenciaFotografia {
  public_id: string;
  url_fotografia: string;
}

export interface ResultadoCorreccion {
  id_solicitud: string;
  id_animal: string;
  estado: "completada";
  version_anterior: number;
  version_resultante: number;
  id_fotografia: string | null;
  requiere_verificacion: boolean;
}

export type CodigoErrorCorreccion =
  | "ERROR_CLOUDINARY"
  | "ERROR_POSTGRESQL"
  | "ERROR_CONEXION"
  | "VERSION_DESACTUALIZADA"
  | "PERMISOS_RETIRADOS"
  | "VERIFICACION_INVALIDA"
  | "DATOS_INVALIDOS"
  | "SIN_CAMBIOS"
  | "ERROR_INTERNO"
  | "CANCELADA_USUARIO";

export class ErrorSolicitud extends Error {
  constructor(
    mensaje: string,
    public readonly estado: number = 400,
  ) {
    super(mensaje);
    this.name = "ErrorSolicitud";
  }
}
