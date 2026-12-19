import test from 'node:test';
import assert from 'node:assert/strict';
import { ubicacionAdmisible } from '../supabase/functions/registrar-animal/ubicacion_inicial.mjs';
import { validarDatos } from '../supabase/functions/registrar-animal/validacion.mjs';

const fecha = '2026-12-18T13:14:20.312000Z';
const gps = { origen:'gps', fecha, referencia:'', latitud:-1.655, longitud:-78.68, precision_m:4 };
const manual = { origen:'manual', fecha, referencia:'Entrada del comedor',
  id_campus:'7a43d9a5-6861-4b12-833d-35023f502fae', id_sector:'2e032aef-1f0f-513b-ae24-f3296a3c959a' };
test('La referencia inicial acepta dos fuentes y no mezcla atributos',()=>{
  assert.equal(ubicacionAdmisible(gps),true);
  assert.equal(ubicacionAdmisible(manual),true);
  for(const dato of [null,{},[],false,{...gps,origen:'qr'},{...manual,latitud:0},
    {...gps,id_sector:manual.id_sector},{...gps,id_zona_habitual:manual.id_sector},
    {...gps,estado:'aprobada'}, {...manual,usuario:'otro'}]) assert.equal(ubicacionAdmisible(dato),false);
});
test('GPS exige números válidos y una hora UTC',()=>{
  for(const cambio of [{latitud:null},{longitud:undefined},{longitud:'-78'},{latitud:91},
    {latitud:NaN},{longitud:Infinity},{latitud:0,longitud:0},{precision_m:-1},
    {fecha:'18/12/2026'},{fecha:''},{fecha:'2026-10-17T11:12:13'}]){
    assert.equal(ubicacionAdmisible({...gps,...cambio}),false);
  }
});
test('Una referencia manual necesita sede, sector y descripción',()=>{
  for(const cambio of [{id_campus:null},{id_campus:manual.id_sector},{id_sector:'texto'},
    {referencia:'   '},{referencia:'a'.repeat(301)},{referencia:'a\nbcde'}, {referencia:45}]) {
    assert.equal(ubicacionAdmisible({...manual,...cambio}),false);
  }
});
test('La validación original de la ficha sigue excluyendo autores, estados y ubicaciones no separadas',()=>{
  const datos={id_animal:'11111111-1111-4111-8111-111111111111',nombre:'Luna',especie:'Gato',raza:'',sexo:'Hembra',descripcion:''};
  assert.equal(validarDatos(datos).nombre,'Luna');
  for (const campo of ['registrado_por','id_zona_habitual','ubicacion_inicial','revision_administrativa']){
    assert.throws(()=>validarDatos({...datos,[campo]:gps}));
  }
});
