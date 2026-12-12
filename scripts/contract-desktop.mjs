#!/usr/bin/env node
// Starts the real Fire Tools desktop server with its device listener on a
// throwaway database, for test/contract/desktop_contract_test.dart.
//
//   node scripts/contract-desktop.mjs <path to a built checkout of fire-tools-inc/app>
//
// The device listener binds loopback. Set FIRE_TOOLS_CONTRACT_HOST=0.0.0.0 to
// bind every interface, as the desktop does for Wi-Fi, and reach it at this
// computer's private or tailnet address. FIRE_TOOLS_CONTRACT_ADDRESSES adds
// origins (comma separated) to the addresses the desktop tells devices.
//
// Prints one JSON line: {"origin": "...", "control": "..."}. `origin` is what a
// device pairs with. `control` is a loopback helper for the test:
//   POST /pairing?access=full|read   a new pairing code
//   POST /revoke-all                 remove every paired device
//   GET  /backups                    how many backups devices asked for
//   *    /desktop/<path>             the desktop's own API, as the desktop app calls it
import { mkdtemp, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createServer as createProbe } from 'node:net';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const appRepo = process.argv[2];
if (!appRepo) {
  console.error('Usage: node scripts/contract-desktop.mjs <path to fire-tools-inc/app>');
  process.exit(2);
}

const freePort = () => new Promise((done, fail) => {
  const probe = createProbe();
  probe.once('error', fail);
  probe.listen(0, '127.0.0.1', () => {
    const { port } = probe.address();
    probe.close(() => done(port));
  });
});

const root = resolve(appRepo);
let embed;
try {
  embed = await import(pathToFileURL(join(root, 'server/dist/embed.js')).href);
} catch (error) {
  console.error(`Could not load the desktop server from ${root}. Build it first (npm run build in server/).`);
  console.error(error);
  process.exit(1);
}

const directory = await mkdtemp(join(tmpdir(), 'fire-tools-contract-'));
let backups = 0;
const server = await embed.startEmbeddedServer({
  dbPath: join(directory, 'synthetic.db'),
  migrationsPath: join(root, 'server/migrations/'),
});
const registry = embed.createDeviceRegistry({ file: join(directory, 'paired-devices.json') });
const listener = await server.openDeviceListener({
  port: await freePort(),
  host: process.env.FIRE_TOOLS_CONTRACT_HOST || '127.0.0.1',
  authenticate: registry.authenticate,
  claimPairing: registry.claim,
  revokeDevice: registry.revoke,
  proveIdentity: registry.prove,
  addresses: () => [
    ...(process.env.FIRE_TOOLS_CONTRACT_ADDRESSES || '').split(',').map((entry) => entry.trim()).filter(Boolean),
    `http://127.0.0.1:${listener.port}`,
  ],
  createBackup: async () => { backups += 1; return { ok: true }; },
  clientDir: join(root, 'dist-electron/'),
  appVersion: '0.0.0-contract',
});

const readBody = async (request) => {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  return Buffer.concat(chunks);
};

const control = createServer(async (request, response) => {
  const url = new URL(request.url ?? '/', 'http://127.0.0.1');
  const json = (status, body) => {
    response.writeHead(status, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(body));
  };
  try {
    if (request.method === 'POST' && url.pathname === '/pairing') {
      const access = url.searchParams.get('access') === 'read' ? 'read' : 'full';
      return json(200, { code: registry.startPairing(access).code });
    }
    if (request.method === 'POST' && url.pathname === '/revoke-all') return json(200, { revoked: registry.revokeAll() });
    if (request.method === 'GET' && url.pathname === '/backups') return json(200, { count: backups });
    if (url.pathname.startsWith('/desktop/')) {
      const body = await readBody(request);
      const upstream = await fetch(`${server.url}/api/v1${url.pathname.slice('/desktop'.length)}${url.search}`, {
        method: request.method,
        headers: { 'Content-Type': 'application/json' },
        body: body.length > 0 ? body : undefined,
      });
      response.writeHead(upstream.status, { 'Content-Type': 'application/json' });
      return response.end(Buffer.from(await upstream.arrayBuffer()));
    }
    return json(404, { error: 'unknown control path' });
  } catch (error) {
    console.error('[contract-desktop] control request failed:', error);
    return json(500, { error: String(error) });
  }
});

const shutdown = async (code) => {
  control.close();
  try {
    await server.close();
  } catch (error) {
    console.error('[contract-desktop] closing the server failed:', error);
  }
  await rm(directory, { recursive: true, force: true });
  process.exit(code);
};
process.on('SIGINT', () => shutdown(0));
process.on('SIGTERM', () => shutdown(0));

control.listen(0, '127.0.0.1', () => {
  const { port } = control.address();
  console.log(JSON.stringify({ origin: `http://127.0.0.1:${listener.port}`, control: `http://127.0.0.1:${port}` }));
});
