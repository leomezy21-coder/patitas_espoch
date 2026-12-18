/// Resultados posibles de una verificacion fisica.
enum ResultadoVerificacionFisica {
  verificada('verificada', 'Verificada'),
  conObservaciones('con_observaciones', 'Con observaciones'),
  noLocalizada('no_localizada', 'Animal no localizado'),
  noCoincide('no_coincide', 'No coincide con la ficha');

  final String valor;
  final String etiqueta;

  const ResultadoVerificacionFisica(this.valor, this.etiqueta);
}

/// Recomendacion emitida por el responsable de revision.
enum TipoRecomendacionRevision {
  favorable('favorable', 'Favorable'),
  desfavorable('desfavorable', 'Desfavorable');

  final String valor;
  final String etiqueta;

  const TipoRecomendacionRevision(this.valor, this.etiqueta);
}

/// Decision emitida por un administrador.
enum DecisionAdministrativaAnimal {
  aprobada('aprobada', 'Aprobar ficha'),
  devuelta('devuelta', 'Devolver para correcciones'),
  rechazada('rechazada', 'Rechazar ficha');

  final String valor;
  final String etiqueta;

  const DecisionAdministrativaAnimal(this.valor, this.etiqueta);
}

/// Categorias oficiales para justificar un rechazo.
enum CategoriaRechazoAnimal {
  animalNoLocalizado('animal_no_localizado', 'Animal no localizado'),
  identidadNoConfirmada('identidad_no_confirmada', 'Identidad no confirmada'),
  datosIncorrectos('datos_incorrectos', 'Datos incorrectos'),
  registroDuplicado('registro_duplicado', 'Registro duplicado'),
  fueraDelAlcance('fuera_del_alcance', 'Fuera del alcance del proyecto'),
  evidenciaInsuficiente('evidencia_insuficiente', 'Evidencia insuficiente'),
  otro('otro', 'Otro motivo');

  final String valor;
  final String etiqueta;

  const CategoriaRechazoAnimal(this.valor, this.etiqueta);
}

class SolicitudEdicionFichaAnimal {
  final String idAnimal;
  final int versionEsperada;
  final String nombre;
  final String especie;
  final String raza;
  final String sexo;
  final String caracteristicasFisicas;
  final String observaciones;
  final String motivo;

  const SolicitudEdicionFichaAnimal({
    required this.idAnimal,
    required this.versionEsperada,
    required this.nombre,
    required this.especie,
    required this.raza,
    required this.sexo,
    required this.caracteristicasFisicas,
    required this.observaciones,
    required this.motivo,
  });
}

class SolicitudVerificacionFisica {
  final String idAnimal;
  final int versionEsperada;
  final ResultadoVerificacionFisica resultado;
  final bool animalLocalizado;
  final bool? coincideCaracteristicas;
  final bool? coincideFotografia;
  final String observaciones;

  const SolicitudVerificacionFisica({
    required this.idAnimal,
    required this.versionEsperada,
    required this.resultado,
    required this.animalLocalizado,
    required this.coincideCaracteristicas,
    required this.coincideFotografia,
    required this.observaciones,
  });
}

class SolicitudRecomendacionRevision {
  final String idAnimal;
  final int versionEsperada;
  final TipoRecomendacionRevision recomendacion;
  final String motivo;
  final String? aspectosPendientes;
  final bool observacionesConfirmadas;

  const SolicitudRecomendacionRevision({
    required this.idAnimal,
    required this.versionEsperada,
    required this.recomendacion,
    required this.motivo,
    this.aspectosPendientes,
    this.observacionesConfirmadas = false,
  });
}

class SolicitudDecisionAdministrativa {
  final String idAnimal;
  final int versionEsperada;
  final String idRecomendacion;
  final DecisionAdministrativaAnimal decision;
  final String motivo;
  final CategoriaRechazoAnimal? categoriaRechazo;
  final String? instruccionesCorreccion;

  const SolicitudDecisionAdministrativa({
    required this.idAnimal,
    required this.versionEsperada,
    required this.idRecomendacion,
    required this.decision,
    required this.motivo,
    this.categoriaRechazo,
    this.instruccionesCorreccion,
  });
}

class SolicitudReaperturaFicha {
  final String idAnimal;
  final int versionEsperada;
  final String motivo;
  final String instrucciones;
  final String aspectosRevision;

  const SolicitudReaperturaFicha({
    required this.idAnimal,
    required this.versionEsperada,
    required this.motivo,
    required this.instrucciones,
    required this.aspectosRevision,
  });
}
