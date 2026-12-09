const https = require('https');
function post(clientId) {
  return new Promise((resolve) => {
    const body = `client_id=${clientId}&scope=repo%20workflow`;
    const req = https.request({
      hostname: 'github.com',
      path: '/login/device/code',
      method: 'POST',
      headers: {
        'Accept': 'application/json',
        'User-Agent': 'gh',
        'Content-Type': 'application/x-www-form-urlencoded',
        'Content-Length': Buffer.byteLength(body)
      }
    }, r => {
      let d = ''; r.on('data', c => d += c);
      r.on('end', () => resolve(`${r.statusCode} ${clientId} -> ${d.slice(0, 160).replace(/\s+/g, ' ')}`));
    });
    req.on('error', e => resolve(`${clientId} -> net ${e.message}`));
    req.write(body); req.end();
  });
}
(async () => {
  for (const id of ['178c6fc778ccc68e1d6a', 'Iv1.b507a08c87ecfe98', '01ab8ac9400c4e429b23', 'Iv23liVemv8A9if9v0F2', 'e1e2f2b0d0c9e5f2a8a1']) {
    console.log(await post(id));
  }
})();
