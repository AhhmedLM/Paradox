import crypto from 'node:crypto';
import http from 'node:http';
import { pathToFileURL } from 'node:url';

import { FALLBACK_TOOLS } from './fallback_tools.js';
import { MediaStore } from './media_store.js';
import { OAuthProvider } from './oauth.js';
import { WsServer } from './ws_server.js';

export function createRelayServer(options = {}) {
  const port = options.port ?? Number(process.env.PORT || 8080);
  const host = options.host ?? '0.0.0.0';
  const signingSecret =
    options.signingSecret ||
    process.env.SIGNING_SECRET ||
    crypto.randomBytes(32).toString('hex');
  const allowUnauthenticated =
    options.allowUnauthenticated ?? process.env.ALLOW_UNAUTHENTICATED === 'true';
  const publicUrlOverride = String(options.publicUrl || process.env.PUBLIC_URL || '').replace(
    /\/+$/,
    '',
  );
  const requestTimeoutMs = options.requestTimeoutMs ?? 45000;

  // Map<deviceId, TabletSession>
  const tablets = new Map();
  let lastCachedTools = FALLBACK_TOOLS;

  const mediaStore = new MediaStore({
    mediaDir: options.mediaDir || process.env.MEDIA_DIR || '/tmp/paradox_media',
    signingSecret,
    ttlSeconds: options.mediaTtlSeconds ?? Number(process.env.MEDIA_TTL_SECONDS || 21600),
    maxFileBytes: options.maxFileBytes ?? 25 * 1024 * 1024,
    maxCacheBytes: options.maxCacheBytes ?? 256 * 1024 * 1024,
    gcsBucket: options.gcsBucket ?? process.env.GCS_BUCKET ?? '',
  });

  const oauth = new OAuthProvider({
    signingSecret,
    ownerPin: options.ownerPin ?? process.env.OWNER_PIN ?? '',
    staticClientId: options.staticClientId ?? process.env.OAUTH_CLIENT_ID ?? '',
    staticClientSecret: options.staticClientSecret ?? process.env.OAUTH_CLIENT_SECRET ?? '',
    resolveTabletByPairingCode: (code) => findTabletByPairingCode(code),
    listConnectedTablets: () =>
      Array.from(tablets.values()).map((t) => ({
        deviceId: t.deviceId,
        deviceName: t.deviceName,
        projectName: t.projectName,
      })),
  });

  const wsServer = new WsServer({
    path: '/ws/tablet',
    maxPayloadBytes: 30 * 1024 * 1024,
    pingIntervalMs: options.wsPingIntervalMs ?? 25000,
  });

  function getPublicBaseUrl(req) {
    if (publicUrlOverride) return publicUrlOverride;
    const reqHost = String(req.headers['x-forwarded-host'] || req.headers.host || `127.0.0.1:${getPort()}`);
    const xfProto = String(req.headers['x-forwarded-proto'] || '').split(',')[0].trim();
    const isLocal = reqHost.startsWith('127.0.0.1') || reqHost.startsWith('localhost');
    const proto = xfProto || (isLocal ? 'http' : 'https');
    return `${proto}://${reqHost}`;
  }

  function getPort() {
    const addr = httpServer.address();
    return addr && typeof addr === 'object' ? addr.port : port;
  }

  function generatePairingCode(preferredPin) {
    if (typeof preferredPin === 'string' && /^\d{6}$/.test(preferredPin.trim())) {
      const taken = findTabletByPairingCode(preferredPin.trim());
      if (!taken) return preferredPin.trim();
    }
    for (let i = 0; i < 20; i++) {
      const candidate = String(crypto.randomInt(100000, 1000000));
      if (!findTabletByPairingCode(candidate)) return candidate;
    }
    return String(crypto.randomInt(100000, 1000000));
  }

  function findTabletByPairingCode(code) {
    if (!code) return null;
    for (const session of tablets.values()) {
      if (session.pairingCode === code && session.ws.isOpen) {
        return session;
      }
    }
    return null;
  }

  function resolveTargetTablet(deviceId) {
    if (deviceId && deviceId !== 'any') {
      const exact = tablets.get(deviceId);
      if (exact && exact.ws.isOpen) return exact;
    }
    // Fallback to most recently active open tablet
    let latest = null;
    for (const session of tablets.values()) {
      if (session.ws.isOpen && (!latest || session.connectedAt >= latest.connectedAt)) {
        latest = session;
      }
    }
    return latest;
  }

  function sendToTablet(tablet, rpcPayload) {
    return new Promise((resolve, reject) => {
      if (!tablet || !tablet.ws.isOpen) {
        reject(new Error('Tablet disconnected'));
        return;
      }
      const reqId = crypto.randomUUID();
      const timer = setTimeout(() => {
        tablet.pendingRequests.delete(reqId);
        reject(new Error('Timed out waiting for Paradox tablet response'));
      }, requestTimeoutMs);

      tablet.pendingRequests.set(reqId, { resolve, reject, timer });
      const sent = tablet.ws.sendJson({
        type: 'mcp_request',
        reqId,
        payload: rpcPayload,
      });
      if (!sent) {
        clearTimeout(timer);
        tablet.pendingRequests.delete(reqId);
        reject(new Error('Failed to send MCP request over WebSocket'));
      }
    });
  }

  wsServer.on('connection', (ws, req) => {
    let registeredDeviceId = null;

    ws.on('message', (raw, isBinary) => {
      if (isBinary) return;
      let msg;
      try {
        msg = JSON.parse(raw);
      } catch (_) {
        return;
      }
      if (!msg || typeof msg !== 'object') return;

      if (msg.type === 'register') {
        const deviceId =
          String(msg.deviceId || '').trim() || `tablet_${crypto.randomBytes(6).toString('hex')}`;
        const prev = tablets.get(deviceId);
        if (prev && prev.ws !== ws) {
          for (const pending of prev.pendingRequests.values()) {
            clearTimeout(pending.timer);
            pending.reject(new Error('Replaced by new tablet connection'));
          }
          prev.pendingRequests.clear();
          prev.ws.close(1000, 'Replaced by new connection');
        }

        const pairingCode = generatePairingCode(msg.preferredPin);
        const session = {
          deviceId,
          deviceName: String(msg.deviceName || 'Paradox Tablet').slice(0, 64),
          projectName: String(msg.projectName || 'مشروع Paradox').slice(0, 120),
          pairingCode,
          ws,
          connectedAt: Date.now(),
          pendingRequests: new Map(),
        };
        tablets.set(deviceId, session);
        registeredDeviceId = deviceId;

        const baseUrl = getPublicBaseUrl(req);
        const tabletToken = oauth.issueTabletToken(deviceId);
        ws.sendJson({
          type: 'registered',
          deviceId,
          pairingCode,
          tabletToken,
          mcpUrl: `${baseUrl}/mcp`,
          mediaUploadUrl: `${baseUrl}/api/media/upload`,
        });
        return;
      }

      if (msg.type === 'project_event' && registeredDeviceId) {
        const session = tablets.get(registeredDeviceId);
        if (session && typeof msg.projectName === 'string') {
          session.projectName = msg.projectName.slice(0, 120);
        }
        return;
      }

      if (msg.type === 'mcp_response' && registeredDeviceId) {
        const session = tablets.get(registeredDeviceId);
        if (!session) return;
        const pending = session.pendingRequests.get(msg.reqId);
        if (!pending) return;
        clearTimeout(pending.timer);
        session.pendingRequests.delete(msg.reqId);
        pending.resolve(msg.payload);
      }
    });

    ws.on('close', () => {
      if (!registeredDeviceId) return;
      const session = tablets.get(registeredDeviceId);
      if (session && session.ws === ws) {
        for (const pending of session.pendingRequests.values()) {
          clearTimeout(pending.timer);
          pending.reject(new Error('Paradox tablet disconnected'));
        }
        session.pendingRequests.clear();
        tablets.delete(registeredDeviceId);
      }
    });
  });

  const sseClients = new Set();

  const httpServer = http.createServer(async (req, res) => {
    addCorsHeaders(res);

    if (req.method === 'OPTIONS') {
      res.writeHead(204);
      res.end();
      return;
    }

    const reqUrl = new URL(req.url || '/', 'http://localhost');
    const pathname = reqUrl.pathname;
    const publicBaseUrl = getPublicBaseUrl(req);

    try {
      // Health & Info
      if (req.method === 'GET' && (pathname === '/' || pathname === '/health')) {
        return sendJson(res, 200, {
          ok: true,
          service: 'paradox-cloud-mcp-relay',
          version: '1.3.0',
          connectedTablets: Array.from(tablets.values()).filter((t) => t.ws.isOpen).length,
          gcsEnabled: mediaStore.usesGcs,
          mcpEndpoint: `${publicBaseUrl}/mcp`,
          wsEndpoint: `${publicBaseUrl.replace(/^http/, 'ws')}/ws/tablet`,
        });
      }

      // OAuth 2.1 Discovery Endpoints (RFC 9728 & RFC 8414)
      if (
        req.method === 'GET' &&
        (pathname === '/.well-known/oauth-protected-resource' ||
          pathname === '/.well-known/oauth-protected-resource/mcp')
      ) {
        return sendJson(res, 200, oauth.protectedResourceMetadata(publicBaseUrl));
      }

      if (
        req.method === 'GET' &&
        (pathname === '/.well-known/oauth-authorization-server' ||
          pathname === '/.well-known/openid-configuration')
      ) {
        return sendJson(res, 200, oauth.authorizationServerMetadata(publicBaseUrl));
      }

      // Dynamic Client Registration (RFC 7591)
      if (req.method === 'POST' && pathname === '/oauth/register') {
        const body = await readJsonBody(req);
        if (!body) {
          return sendJson(res, 400, { error: 'invalid_client_metadata' });
        }
        const result = oauth.handleRegister(body);
        return sendJson(res, result.status, result.body);
      }

      // OAuth Authorization Consent Screen
      if (req.method === 'GET' && pathname === '/oauth/authorize') {
        const queryObj = Object.fromEntries(reqUrl.searchParams.entries());
        const rendered = oauth.renderAuthorizePage(queryObj);
        return sendHtml(res, rendered.status, rendered.html);
      }

      if (req.method === 'POST' && pathname === '/oauth/authorize') {
        const params = await readFormOrJsonBody(req);
        const result = oauth.handleAuthorizeSubmit(params || {});
        if (result.status === 302 && result.location) {
          res.writeHead(302, { Location: result.location });
          res.end();
          return;
        }
        return sendHtml(res, result.status, result.html || 'Authorization failed');
      }

      // OAuth Token Endpoint
      if (req.method === 'POST' && pathname === '/oauth/token') {
        const params = await readFormOrJsonBody(req);
        if (!params) {
          return sendJson(res, 400, { error: 'invalid_request' });
        }
        const result = oauth.handleToken(params, req.headers);
        return sendJson(res, result.status, result.body, {
          'Cache-Control': 'no-store',
          Pragma: 'no-cache',
        });
      }

      // Binary / Base64 Media Upload (for images & audio outside JSON)
      if (req.method === 'POST' && pathname === '/api/media/upload') {
        const authHeader = req.headers.authorization || '';
        const allowed =
          allowUnauthenticated ||
          Boolean(oauth.verifyTabletToken(authHeader)) ||
          Boolean(oauth.verifyAccessToken(authHeader));
        if (!allowed) {
          return sendJson(res, 401, {
            ok: false,
            error: 'unauthorized',
            message: 'Bearer tablet token or OAuth access token required',
          });
        }

        const contentType = String(req.headers['content-type'] || 'application/octet-stream');
        let buffer;
        let filename = String(req.headers['x-filename'] || reqUrl.searchParams.get('filename') || 'media.bin');
        let mimeType = contentType.split(';')[0].trim();

        if (mimeType === 'application/json') {
          const body = await readJsonBody(req, 35 * 1024 * 1024);
          if (!body || typeof body.base64 !== 'string' || !body.base64) {
            return sendJson(res, 400, { ok: false, error: 'Missing base64 media payload' });
          }
          buffer = Buffer.from(body.base64, 'base64');
          filename = String(body.filename || filename);
          mimeType = String(body.mimeType || 'application/octet-stream');
        } else {
          buffer = await readRawBody(req, mediaStore.maxFileBytes + 1024);
        }

        const saved = await mediaStore.save({
          buffer,
          filename,
          mimeType,
          publicBaseUrl,
        });
        return sendJson(res, 200, { ok: true, ...saved });
      }

      // Signed Media Download
      if ((req.method === 'GET' || req.method === 'HEAD') && pathname.startsWith('/media/')) {
        const mediaId = pathname.slice('/media/'.length);
        const exp = reqUrl.searchParams.get('exp') || '';
        const sig = reqUrl.searchParams.get('sig') || '';
        if (!mediaStore.verifySignature(mediaId, exp, sig)) {
          return sendJson(res, 403, { ok: false, error: 'Invalid or expired media signature' });
        }
        const entry = await mediaStore.get(mediaId);
        if (!entry) {
          return sendJson(res, 404, { ok: false, error: 'Media not found or expired' });
        }
        res.writeHead(200, {
          'Content-Type': entry.mimeType,
          'Content-Length': entry.sizeBytes,
          'Content-Disposition': `inline; filename="${entry.filename}"`,
          'Cache-Control': 'private, max-age=3600',
        });
        if (req.method === 'HEAD') {
          res.end();
        } else {
          res.end(entry.buffer);
        }
        return;
      }

      // MCP Streamable HTTP Endpoint (/mcp)
      if (pathname === '/mcp') {
        const authHeader = req.headers.authorization || '';
        const authContext = allowUnauthenticated
          ? { deviceId: 'any', scope: 'mcp:tools mcp:media', clientId: 'local' }
          : oauth.verifyAccessToken(authHeader);

        if (!authContext) {
          res.writeHead(401, {
            'Content-Type': 'application/json',
            'WWW-Authenticate': `Bearer resource_metadata="${publicBaseUrl}/.well-known/oauth-protected-resource", scope="mcp:tools mcp:media"`,
          });
          res.end(JSON.stringify({ error: 'unauthorized', message: 'Valid OAuth Bearer token required' }));
          return;
        }

        if (req.method === 'DELETE') {
          res.writeHead(204);
          res.end();
          return;
        }

        if (req.method === 'GET') {
          const accept = String(req.headers.accept || '');
          if (!accept.includes('text/event-stream')) {
            return sendJson(res, 405, { error: 'Method Not Allowed (use POST or Accept: text/event-stream)' });
          }
          res.writeHead(200, {
            'Content-Type': 'text/event-stream; charset=utf-8',
            'Cache-Control': 'no-cache',
            Connection: 'keep-alive',
          });
          res.write(': connected\n\n');
          sseClients.add(res);
          const pingTimer = setInterval(() => {
            if (!res.writableEnded) res.write(': ping\n\n');
          }, 25000);
          req.on('close', () => {
            clearInterval(pingTimer);
            sseClients.delete(res);
          });
          return;
        }

        if (req.method === 'POST') {
          const rpcBody = await readJsonBody(req, 10 * 1024 * 1024);
          if (!rpcBody || rpcBody.jsonrpc !== '2.0') {
            return sendJson(res, 400, {
              jsonrpc: '2.0',
              id: rpcBody?.id ?? null,
              error: { code: -32600, message: 'Invalid JSON-RPC 2.0 request' },
            });
          }

          const incomingSession = req.headers['mcp-session-id'];
          const sessionId =
            typeof incomingSession === 'string' && incomingSession.trim()
              ? incomingSession.trim()
              : crypto.randomUUID();
          const method = String(rpcBody.method || '');
          const id = rpcBody.id ?? null;

          if (method === 'notifications/initialized' || id === null) {
            res.writeHead(202, { 'Mcp-Session-Id': sessionId });
            res.end();
            return;
          }

          if (method === 'initialize') {
            const clientProto = String(rpcBody.params?.protocolVersion || '2025-03-26');
            const protocolVersion = clientProto === '2025-06-18' ? '2025-06-18' : '2025-03-26';
            return sendJson(
              res,
              200,
              {
                jsonrpc: '2.0',
                id,
                result: {
                  protocolVersion,
                  capabilities: {
                    tools: { listChanged: true },
                    resources: { subscribe: false, listChanged: false },
                  },
                  serverInfo: {
                    name: 'paradox-25d-studio-cloud',
                    version: '1.3.0',
                  },
                },
              },
              { 'Mcp-Session-Id': sessionId },
            );
          }

          if (method === 'ping') {
            return sendJson(res, 200, { jsonrpc: '2.0', id, result: {} }, { 'Mcp-Session-Id': sessionId });
          }

          const tablet = resolveTargetTablet(authContext.deviceId);
          if (!tablet) {
            if (method === 'tools/list') {
              return sendJson(
                res,
                200,
                { jsonrpc: '2.0', id, result: { tools: lastCachedTools } },
                { 'Mcp-Session-Id': sessionId },
              );
            }
            if (method === 'resources/list') {
              return sendJson(
                res,
                200,
                {
                  jsonrpc: '2.0',
                  id,
                  result: {
                    resources: [
                      {
                        uri: 'paradox://project/current',
                        name: 'Current Paradox 2.5D Project',
                        mimeType: 'application/json',
                      },
                      {
                        uri: 'paradox://project/schema',
                        name: 'Paradox Command & Scene Schema',
                        mimeType: 'application/json',
                      },
                    ],
                  },
                },
                { 'Mcp-Session-Id': sessionId },
              );
            }

            return sendJson(
              res,
              200,
              {
                jsonrpc: '2.0',
                id,
                result: {
                  isError: true,
                  content: [
                    {
                      type: 'text',
                      text:
                        'تطبيق Paradox غير متصل بالسحابة حالياً. يرجى فتح التطبيق على التابلت وتفعيل خيار «الربط السحابي — Gemini Task Mode» من لوحة الذكاء AI ثم إعادة المحاولة.',
                    },
                  ],
                },
              },
              { 'Mcp-Session-Id': sessionId },
            );
          }

          const tabletResponse = await sendToTablet(tablet, rpcBody);
          if (method === 'tools/list' && Array.isArray(tabletResponse?.result?.tools)) {
            lastCachedTools = tabletResponse.result.tools;
          }
          return sendJson(res, 200, tabletResponse, { 'Mcp-Session-Id': sessionId });
        }

        return sendJson(res, 405, { error: 'Method Not Allowed' });
      }

      return sendJson(res, 404, { ok: false, error: `Not Found: ${pathname}` });
    } catch (err) {
      const code = err?.statusCode || 500;
      return sendJson(res, code, { ok: false, error: err?.message || 'Internal Server Error' });
    }
  });

  wsServer.attach(httpServer);

  const cleanupTimer = setInterval(() => {
    mediaStore.cleanupExpired().catch(() => {});
  }, 15 * 60 * 1000);
  if (cleanupTimer.unref) cleanupTimer.unref();

  return {
    server: httpServer,
    wsServer,
    mediaStore,
    oauth,
    tablets,
    get port() {
      return getPort();
    },
    async start() {
      await new Promise((resolve) => {
        httpServer.listen(port, host, resolve);
      });
      return getPort();
    },
    async stop() {
      clearInterval(cleanupTimer);
      for (const client of sseClients) {
        try {
          client.end();
        } catch (_) {}
      }
      sseClients.clear();
      wsServer.closeAll();
      await new Promise((resolve) => httpServer.close(resolve));
    },
  };
}

function addCorsHeaders(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, Mcp-Session-Id, X-Filename');
  res.setHeader('Access-Control-Expose-Headers', 'Mcp-Session-Id');
}

function sendJson(res, statusCode, body, extraHeaders = {}) {
  const json = JSON.stringify(body);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    ...extraHeaders,
  });
  res.end(json);
}

function sendHtml(res, statusCode, html) {
  res.writeHead(statusCode, {
    'Content-Type': 'text/html; charset=utf-8',
  });
  res.end(html);
}

async function readRawBody(req, maxBytes = 25 * 1024 * 1024) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > maxBytes) {
      const err = new Error('Payload too large');
      err.statusCode = 413;
      throw err;
    }
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

async function readJsonBody(req, maxBytes = 10 * 1024 * 1024) {
  const buf = await readRawBody(req, maxBytes);
  const raw = buf.toString('utf8').trim();
  if (!raw) return {};
  try {
    const decoded = JSON.parse(raw);
    return decoded && typeof decoded === 'object' ? decoded : null;
  } catch (_) {
    return null;
  }
}

async function readFormOrJsonBody(req) {
  const buf = await readRawBody(req, 2 * 1024 * 1024);
  const raw = buf.toString('utf8').trim();
  if (!raw) return {};
  const contentType = String(req.headers['content-type'] || '').toLowerCase();
  if (contentType.includes('application/x-www-form-urlencoded')) {
    return Object.fromEntries(new URLSearchParams(raw).entries());
  }
  try {
    const decoded = JSON.parse(raw);
    return decoded && typeof decoded === 'object' ? decoded : null;
  } catch (_) {
    return Object.fromEntries(new URLSearchParams(raw).entries());
  }
}

const isMain = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isMain) {
  const relay = createRelayServer();
  relay.start().then((listeningPort) => {
    console.log(
      JSON.stringify({
        event: 'paradox_cloud_mcp_relay_started',
        port: listeningPort,
        gcsEnabled: relay.mediaStore.usesGcs,
      }),
    );
  });
}
