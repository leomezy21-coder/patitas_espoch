// Service Worker administrado por Patitas ESPOCH.
// PATITAS_CONTROL_ENTORNO
// Firebase Messaging solo se habilita en los dominios oficiales.

const dominiosProduccion = new Set([
  'patitas-espoch.web.app',
  'patitas-espoch.firebaseapp.com'
]);

const esProduccion =
  self.location.protocol === 'https:' &&
  dominiosProduccion.has(self.location.hostname);

if (esProduccion) {
  importScripts('https://www.gstatic.com/firebasejs/13.3.0/firebase-app-compat.js');
  importScripts('https://www.gstatic.com/firebasejs/13.3.0/firebase-messaging-compat.js');

  firebase.initializeApp({
    "apiKey": "AIzaSyCxcmzVsozY1-Xw-pl44PEOfHTSZ-ExNF8",
    "appId": "1:260315922943:web:c55a7badfd4a0335dc27ca",
    "messagingSenderId": "260315922943",
    "projectId": "patitas-espoch",
    "authDomain": "patitas-espoch.firebaseapp.com",
    "storageBucket": "patitas-espoch.firebasestorage.app",
    "measurementId": "G-Z1X2M0FEKR"
  });

  const messaging = firebase.messaging();
} else {
  self.addEventListener('install', () => {
    self.skipWaiting();
  });

  self.addEventListener('activate', (evento) => {
    evento.waitUntil(self.registration.unregister());
  });
}

// Your own code goes below this line. FlutterFire CLI does not touch it.
