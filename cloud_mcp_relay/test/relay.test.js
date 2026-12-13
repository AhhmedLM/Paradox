import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { createRelayServer } from '../src/server.js';

function pkceChallenge(verifier) {
  return crypto.createHash('sha256').update(verifier).digest('base64url');
}

async function setupRelay() {
  const mediaDir = await fs.mkdtemp(path.join(os.tmpdir(), 'paradox_relay_test_'));
  const relay = createRelayServer({
    port: 0,
    host: '127.0.0.1',
    signingSecret: 'test-secret-0123456789abcdef',
    mediaDir,
    wsPingIntervalMs: 0,
  });
  const port = await relay.start();
  const baseUrl = `http://127.0.0.1:${port}`;
  return {
    relay,
    port,
    baseUrl,
    mediaDir,
    async cleanup() {
      await relay.stop();
      await fs.rm(mediaDir, { recursive: true, force: true });
    },
  };
}

test('Discovery metadata, DCR, OAuth 2.1 PKCE, WebSocket MCP forwarding, and media upload/download', async () => {
  const env = await setupRelay();
  let ws;
  try {
    // 1. Health & OAuth discovery
    const healthRes = await fetch(`${env.baseUrl}/health`);
    assert.equal(healthRes.status, 200);
    const health = await healthRes.json();
    assert.equal(health.ok, true);

    const prRes = await fetch(`${env.baseUrl}/.well-known/oauth-protected-resource`);
    assert.equal(prRes.status, 200);
    const prJson = await prRes.json();
    assert.equal(prJson.resource, `${env.baseUrl}/mcp`);

    const asRes = await fetch(`${env.baseUrl}/.well-known/oauth-authorization-server`);
    assert.equal(asRes.status, 200);
    const asJson = await asRes.json();
    assert.equal(asJson.registration_endpoint, `${env.baseUrl}/oauth/register`);

    // Unauthenticated /mcp returns 401 with WWW-Authenticate
    const unauthRes = await fetch(`${env.baseUrl}/mcp`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} }),
    });
    assert.equal(unauthRes.status, 401);
    assert.match(unauthRes.headers.get('www-authenticate') || '', /oauth-protected-resource/);

    // 2. Dynamic Client Registration
    const redirectUri = 'https://gemini.google.com/oauth/callback';
    const dcrRes = await fetch(`${env.baseUrl}/oauth/register`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        client_name: 'Gemini Test Client',
        redirect_uris: [redirectUri],
        token_endpoint_auth_method: 'none',
      }),
    });
    assert.equal(dcrRes.status, 201);
    const dcr = await dcrRes.json();
    assert.ok(dcr.client_id.startsWith('dcr_'));

    // 3. Connect mock Paradox tablet over RFC 6455 WebSocket
    ws = new WebSocket(`ws://127.0.0.1:${env.port}/ws/tablet`);
    const registered = await new Promise((resolve, reject) => {
      ws.addEventListener('open', () => {
        ws.send(
          JSON.stringify({
            type: 'register',
            deviceId: 'tab_test_1',
            deviceName: 'Galaxy Tab S9',
            projectName: 'مشهد السديم',
          }),
        );
      });
      ws.addEventListener('message', (event) => {
        const msg = JSON.parse(String(event.data));
        if (msg.type === 'registered') resolve(msg);
      });
      ws.addEventListener('error', reject);
    });

    assert.match(registered.pairingCode, /^\d{6}$/);
    assert.ok(registered.tabletToken);

    // Handle MCP requests arriving on tablet WebSocket
    ws.addEventListener('message', (event) => {
      const msg = JSON.parse(String(event.data));
      if (msg.type !== 'mcp_request') return;
      const rpc = msg.payload;
      if (rpc.method === 'tools/list') {
        ws.send(
          JSON.stringify({
            type: 'mcp_response',
            reqId: msg.reqId,
            payload: {
              jsonrpc: '2.0',
              id: rpc.id,
              result: {
                tools: [{ name: 'render_preview_frame', description: 'render', inputSchema: { type: 'object' } }],
              },
            },
          }),
        );
      } else if (rpc.method === 'tools/call') {
        ws.send(
          JSON.stringify({
            type: 'mcp_response',
            reqId: msg.reqId,
            payload: {
              jsonrpc: '2.0',
              id: rpc.id,
              result: {
                isError: false,
                content: [
                  { type: 'text', text: 'Rendered frame at 1.5s' },
                  { type: 'image', data: Buffer.from('fake-png-bytes').toString('base64'), mimeType: 'image/png' },
                ],
              },
            },
          }),
        );
      }
    });

    // 4. OAuth 2.1 + PKCE flow
    const verifier = 'super-secret-pkce-verifier-string-1234567890';
    const challenge = pkceChallenge(verifier);

    // GET /oauth/authorize renders HTML pairing page
    const authPageUrl = new URL(`${env.baseUrl}/oauth/authorize`);
    authPageUrl.searchParams.set('client_id', dcr.client_id);
    authPageUrl.searchParams.set('redirect_uri', redirectUri);
    authPageUrl.searchParams.set('response_type', 'code');
    authPageUrl.searchParams.set('state', 'st1');
    authPageUrl.searchParams.set('code_challenge', challenge);
    authPageUrl.searchParams.set('code_challenge_method', 'S256');
    const authPageRes = await fetch(authPageUrl);
    assert.equal(authPageRes.status, 200);
    const authPageHtml = await authPageRes.text();
    assert.match(authPageHtml, /pairing_code/);

    // Wrong pairing code stays on consent page with 400
    const badConsent = await fetch(`${env.baseUrl}/oauth/authorize`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      redirect: 'manual',
      body: new URLSearchParams({
        client_id: dcr.client_id,
        redirect_uri: redirectUri,
        response_type: 'code',
        state: 'xyz',
        code_challenge: challenge,
        code_challenge_method: 'S256',
        pairing_code: '000000',
      }),
    });
    assert.equal(badConsent.status, 400);

    // Valid pairing code issues redirect with code
    const goodConsent = await fetch(`${env.baseUrl}/oauth/authorize`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      redirect: 'manual',
      body: new URLSearchParams({
        client_id: dcr.client_id,
        redirect_uri: redirectUri,
        response_type: 'code',
        state: 'state_abc',
        code_challenge: challenge,
        code_challenge_method: 'S256',
        pairing_code: `${registered.pairingCode.slice(0, 3)} ${registered.pairingCode.slice(3)}`,
      }),
    });
    assert.equal(goodConsent.status, 302);
    const location = new URL(goodConsent.headers.get('location'));
    assert.equal(location.searchParams.get('state'), 'state_abc');
    const authCode = location.searchParams.get('code');
    assert.ok(authCode);

    // Wrong PKCE verifier rejected
    const wrongVerifierRes = await fetch(`${env.baseUrl}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'authorization_code',
        code: authCode,
        redirect_uri: redirectUri,
        client_id: dcr.client_id,
        code_verifier: 'wrong-verifier',
      }),
    });
    assert.equal(wrongVerifierRes.status, 400);

    // Valid PKCE verifier succeeds
    const tokenRes = await fetch(`${env.baseUrl}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'authorization_code',
        code: authCode,
        redirect_uri: redirectUri,
        client_id: dcr.client_id,
        code_verifier: verifier,
      }),
    });
    assert.equal(tokenRes.status, 200);
    const tokens = await tokenRes.json();
    assert.ok(tokens.access_token);
    assert.ok(tokens.refresh_token);

    // Replay of used auth code must fail
    const replayRes = await fetch(`${env.baseUrl}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'authorization_code',
        code: authCode,
        redirect_uri: redirectUri,
        client_id: dcr.client_id,
        code_verifier: verifier,
      }),
    });
    assert.equal(replayRes.status, 400);

    // Refresh token grant succeeds
    const refreshRes = await fetch(`${env.baseUrl}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'refresh_token',
        refresh_token: tokens.refresh_token,
        client_id: dcr.client_id,
      }),
    });
    assert.equal(refreshRes.status, 200);
    const refreshed = await refreshRes.json();
    assert.ok(refreshed.access_token);

    // 5. MCP Streamable HTTP initialize + tools/list + tools/call
    const initRes = await fetch(`${env.baseUrl}/mcp`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${refreshed.access_token}`,
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'initialize',
        params: { protocolVersion: '2025-06-18' },
      }),
    });
    assert.equal(initRes.status, 200);
    const sessionId = initRes.headers.get('mcp-session-id');
    assert.ok(sessionId);
    const initBody = await initRes.json();
    assert.equal(initBody.result.protocolVersion, '2025-06-18');

    const callRes = await fetch(`${env.baseUrl}/mcp`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${refreshed.access_token}`,
        'Mcp-Session-Id': sessionId,
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 2,
        method: 'tools/call',
        params: { name: 'render_preview_frame', arguments: { time: 1.5 } },
      }),
    });
    assert.equal(callRes.status, 200);
    const callBody = await callRes.json();
    assert.equal(callBody.result.isError, false);
    assert.equal(callBody.result.content[1].type, 'image');

    // 6. Binary & JSON media upload + signed download + tamper rejection
    const audioSample = Buffer.from('RIFFdemoWAVEfmt data12345');
    const upRawRes = await fetch(`${env.baseUrl}/api/media/upload`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${registered.tabletToken}`,
        'Content-Type': 'audio/wav',
        'X-Filename': 'beat.wav',
      },
      body: audioSample,
    });
    assert.equal(upRawRes.status, 200);
    const upRaw = await upRawRes.json();
    assert.equal(upRaw.ok, true);
    assert.equal(upRaw.mimeType, 'audio/wav');

    const dlRes = await fetch(upRaw.url);
    assert.equal(dlRes.status, 200);
    assert.equal(dlRes.headers.get('content-type'), 'audio/wav');
    const dlBuf = Buffer.from(await dlRes.arrayBuffer());
    assert.deepEqual(dlBuf, audioSample);

    // Tampered signature rejected
    const badDl = await fetch(`${upRaw.url}tamper`);
    assert.equal(badDl.status, 403);

    // JSON base64 upload via OAuth token
    const imgBytes = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    const upJsonRes = await fetch(`${env.baseUrl}/api/media/upload`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${refreshed.access_token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        filename: 'sprite.png',
        mimeType: 'image/png',
        base64: imgBytes.toString('base64'),
      }),
    });
    assert.equal(upJsonRes.status, 200);
    const upJson = await upJsonRes.json();
    const dlImg = Buffer.from(await (await fetch(upJson.url)).arrayBuffer());
    assert.deepEqual(dlImg, imgBytes);

    // DELETE /mcp returns 204
    const delRes = await fetch(`${env.baseUrl}/mcp`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${refreshed.access_token}` },
    });
    assert.equal(delRes.status, 204);

    // 7. Offline tablet graceful fallback
    ws.close();
    await new Promise((r) => setTimeout(r, 40));

    const offlineList = await fetch(`${env.baseUrl}/mcp`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${refreshed.access_token}`,
      },
      body: JSON.stringify({ jsonrpc: '2.0', id: 10, method: 'tools/list', params: {} }),
    });
    assert.equal(offlineList.status, 200);
    const offlineListBody = await offlineList.json();
    assert.ok(offlineListBody.result.tools.length > 0);

    const offlineCall = await fetch(`${env.baseUrl}/mcp`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${refreshed.access_token}`,
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 11,
        method: 'tools/call',
        params: { name: 'get_project_state', arguments: {} },
      }),
    });
    assert.equal(offlineCall.status, 200);
    const offlineCallBody = await offlineCall.json();
    assert.equal(offlineCallBody.result.isError, true);
  } finally {
    ws?.close();
    await env.cleanup();
  }
});
