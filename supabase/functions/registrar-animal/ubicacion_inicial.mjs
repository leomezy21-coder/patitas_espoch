// Solo forma y límites. PostGIS resuelve y valida la pertenencia real.
const id = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const fechaUTC = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$/;
export function ubicacionAdmisible(u) {
  if (!u || typeof u !== 'object' || Array.isArray(u) ||
      typeof u.fecha !== 'string' || !fechaUTC.test(u.fecha) ||
      !Number.isFinite(Date.parse(u.fecha)) ||
      typeof u.referencia !== 'string' || [...u.referencia].length > 300 ||
      /[\u0000-\u001f\u007f]/u.test(u.referencia)) return false;
  const campos = ['origen', 'fecha', 'referencia'];
  if (u.origen === 'gps') {
    campos.push('latitud', 'longitud', 'precision_m');
    if (!Number.isFinite(u.latitud) || Math.abs(u.latitud) > 90 ||
        !Number.isFinite(u.longitud) || Math.abs(u.longitud) > 180 ||
        (u.latitud === 0 && u.longitud === 0) ||
        ('precision_m' in u && (!Number.isFinite(u.precision_m) || u.precision_m < 0))) return false;
  } else if (u.origen === 'manual') {
    campos.push('id_campus','id_sector');
    if (![u.id_campus, u.id_sector].every(x => typeof x === 'string' && id.test(x)) ||
        u.id_campus.toLowerCase() === u.id_sector.toLowerCase() ||
        [...u.referencia.trim()].length < 5) return false;
  } else return false;
  return Object.keys(u).every(c => campos.includes(c));
}
