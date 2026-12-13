import crypto from 'node:crypto';

export function signCompactPayload(payloadObj, secret) {
  const encoded = Buffer.from(JSON.stringify(payloadObj), 'utf8').toString('base64url');
  const sig = crypto.createHmac('sha256', secret).update(encoded).digest('base64url');
  return `${encoded}.${sig}`;
}

export function verifyCompactPayload(token, secret) {
  if (typeof token !== 'string' || !token.includes('.')) return null;
  const dot = token.indexOf('.');
  const encoded = token.slice(0, dot);
  const sig = token.slice(dot + 1);
  if (!encoded || !sig) return null;

  const expected = crypto.createHmac('sha256', secret).update(encoded).digest('base64url');
  const a = Buffer.from(sig, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;

  try {
    const parsed = JSON.parse(Buffer.from(encoded, 'base64url').toString('utf8'));
    if (!parsed || typeof parsed !== 'object') return null;
    const nowSec = Math.floor(Date.now() / 1000);
    if (typeof parsed.exp === 'number' && nowSec > parsed.exp) return null;
    return parsed;
  } catch (_) {
    return null;
  }
}

export function escapeHtml(str) {
  return String(str ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

export class OAuthProvider {
  constructor({
    signingSecret,
    ownerPin = '',
    staticClientId = '',
    staticClientSecret = '',
    resolveTabletByPairingCode,
    listConnectedTablets,
  } = {}) {
    if (!signingSecret) {
      throw new Error('OAuthProvider requires signingSecret');
    }
    this.signingSecret = signingSecret;
    this.ownerPin = String(ownerPin || '').trim();
    this.staticClientId = String(staticClientId || '').trim();
    this.staticClientSecret = String(staticClientSecret || '').trim();
    this.resolveTabletByPairingCode = resolveTabletByPairingCode;
    this.listConnectedTablets = listConnectedTablets || (() => []);
    this._usedAuthCodes = new Map();
  }

  protectedResourceMetadata(publicBaseUrl) {
    const base = publicBaseUrl.replace(/\/+$/, '');
    return {
      resource: `${base}/mcp`,
      authorization_servers: [base],
      bearer_methods_supported: ['header'],
      scopes_supported: ['mcp:tools', 'mcp:media'],
    };
  }

  authorizationServerMetadata(publicBaseUrl) {
    const base = publicBaseUrl.replace(/\/+$/, '');
    return {
      issuer: base,
      authorization_endpoint: `${base}/oauth/authorize`,
      token_endpoint: `${base}/oauth/token`,
      registration_endpoint: `${base}/oauth/register`,
      response_types_supported: ['code'],
      response_modes_supported: ['query'],
      grant_types_supported: ['authorization_code', 'refresh_token'],
      code_challenge_methods_supported: ['S256'],
      token_endpoint_auth_methods_supported: ['none', 'client_secret_post', 'client_secret_basic'],
      scopes_supported: ['mcp:tools', 'mcp:media'],
    };
  }

  handleRegister(body) {
    const redirectUris = body?.redirect_uris;
    if (!Array.isArray(redirectUris) || redirectUris.length === 0) {
      return {
        status: 400,
        body: {
          error: 'invalid_redirect_uri',
          error_description: 'redirect_uris must be a non-empty array',
        },
      };
    }

    for (const uri of redirectUris) {
      try {
        const parsed = new URL(String(uri));
        if (!['https:', 'http:'].includes(parsed.protocol)) {
          throw new Error('Unsupported protocol');
        }
      } catch (_) {
        return {
          status: 400,
          body: {
            error: 'invalid_redirect_uri',
            error_description: `Invalid redirect_uri: ${uri}`,
          },
        };
      }
    }

    const requestedAuthMethod = String(body?.token_endpoint_auth_method || 'none');
    const authMethod = ['none', 'client_secret_post', 'client_secret_basic'].includes(requestedAuthMethod)
      ? requestedAuthMethod
      : 'none';

    const issuedAt = Math.floor(Date.now() / 1000);
    const clientPayload = {
      t: 'dcr_client',
      r: redirectUris.map(String),
      a: authMethod,
      n: String(body?.client_name || 'Gemini Connected App').slice(0, 80),
      iat: issuedAt,
    };
    const clientId = `dcr_${signCompactPayload(clientPayload, this.signingSecret)}`;
    const clientSecret =
      authMethod === 'none' ? undefined : this._deriveClientSecret(clientId);

    return {
      status: 201,
      body: {
        client_id: clientId,
        ...(clientSecret ? { client_secret: clientSecret, client_secret_expires_at: 0 } : {}),
        client_id_issued_at: issuedAt,
        client_name: clientPayload.n,
        redirect_uris: clientPayload.r,
        grant_types: ['authorization_code', 'refresh_token'],
        response_types: ['code'],
        token_endpoint_auth_method: authMethod,
      },
    };
  }

  _deriveClientSecret(clientId) {
    return crypto
      .createHmac('sha256', this.signingSecret)
      .update(`client_secret:${clientId}`)
      .digest('base64url');
  }

  _validateClient(clientId, redirectUri = null) {
    if (typeof clientId !== 'string' || !clientId) return null;
    if (this.staticClientId && clientId === this.staticClientId) {
      return {
        clientId,
        authMethod: this.staticClientSecret ? 'client_secret_post' : 'none',
        redirectUris: null,
        clientName: 'Configured OAuth Client',
        isStatic: true,
      };
    }
    if (clientId.startsWith('dcr_')) {
      const payload = verifyCompactPayload(clientId.slice(4), this.signingSecret);
      if (!payload || payload.t !== 'dcr_client') return null;
      const uris = Array.isArray(payload.r) ? payload.r : [];
      if (redirectUri && !uris.includes(redirectUri)) return null;
      return {
        clientId,
        authMethod: payload.a || 'none',
        redirectUris: uris,
        clientName: payload.n || 'MCP Client',
        isStatic: false,
      };
    }
    return null;
  }

  _verifyClientSecret(clientInfo, suppliedSecret) {
    if (clientInfo.authMethod === 'none') return true;
    if (!suppliedSecret) return false;
    const expected = clientInfo.isStatic
      ? this.staticClientSecret
      : this._deriveClientSecret(clientInfo.clientId);
    const a = Buffer.from(String(suppliedSecret), 'utf8');
    const b = Buffer.from(String(expected), 'utf8');
    return a.length === b.length && crypto.timingSafeEqual(a, b);
  }

  renderAuthorizePage(query, { errorMessage = '', status = 200 } = {}) {
    const clientId = String(query.client_id || '');
    const redirectUri = String(query.redirect_uri || '');
    const responseType = String(query.response_type || '');
    const state = String(query.state || '');
    const codeChallenge = String(query.code_challenge || '');
    const codeChallengeMethod = String(query.code_challenge_method || 'S256');
    const scope = String(query.scope || 'mcp:tools mcp:media');
    const resource = String(query.resource || '');

    const clientInfo = this._validateClient(clientId, redirectUri);
    if (!clientInfo) {
      return {
        status: 400,
        html: this._errorHtml('Invalid client_id or redirect_uri'),
      };
    }
    if (responseType !== 'code') {
      return {
        status: 400,
        html: this._errorHtml('response_type must be code'),
      };
    }
    if (!codeChallenge || codeChallengeMethod !== 'S256') {
      return {
        status: 400,
        html: this._errorHtml('PKCE S256 (code_challenge + code_challenge_method=S256) is required'),
      };
    }

    const tablets = this.listConnectedTablets();
    const statusText =
      tablets.length > 0
        ? `التابلت متصل الآن: ${tablets.map((t) => `${t.deviceName} (${t.projectName})`).join('، ')}`
        : this.ownerPin
          ? 'لا يوجد تابلت متصل حالياً — يمكنك المصادقة باستخدام رمز المالك (OWNER_PIN).'
          : 'افتح تطبيق Paradox على التابلت وفعّل «الربط السحابي» للحصول على رمز الاقتران.';

    const html = `<!doctype html>
<html lang="ar" dir="rtl">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>ربط Paradox مع Gemini</title>
  <style>
    :root { color-scheme: dark; }
    body {
      margin: 0; font-family: system-ui, -apple-system, sans-serif;
      background: #000; color: #f2f2f2; min-height: 100vh;
      display: grid; place-items: center; padding: 20px;
    }
    .card {
      width: 100%; max-width: 420px; background: #121212;
      border: 1px solid #2b2b2b; border-radius: 14px; padding: 24px;
      box-sizing: border-box;
    }
    h1 { margin: 0 0 8px; font-size: 19px; font-weight: 700; }
    p { margin: 0 0 14px; color: #9c9c9c; font-size: 13px; line-height: 1.55; }
    .status {
      background: #0a0a0a; border: 1px solid #242424; border-radius: 9px;
      padding: 10px 12px; font-size: 12px; color: #d8d8d8; margin-bottom: 16px;
    }
    .err {
      background: #251515; border: 1px solid #7f3939; border-radius: 9px;
      padding: 10px 12px; font-size: 12.5px; color: #f5a6a6; margin-bottom: 14px;
    }
    label { display: block; font-size: 12.5px; color: #d8d8d8; margin-bottom: 6px; }
    input[type="text"] {
      width: 100%; box-sizing: border-box; padding: 12px; border-radius: 9px;
      border: 1px solid #3d3d3d; background: #0a0a0a; color: #fff;
      font-size: 20px; letter-spacing: 5px; text-align: center;
      font-family: ui-monospace, monospace; direction: ltr;
    }
    button {
      width: 100%; margin-top: 16px; padding: 12px; border: 0; border-radius: 99px;
      background: #eaeaea; color: #000; font-weight: 700; font-size: 14px; cursor: pointer;
    }
    button:hover { background: #fff; }
    .meta { margin-top: 14px; font-size: 11px; color: #666; text-align: center; }
  </style>
</head>
<body>
  <div class="card">
    <h1>ربط Paradox 2.5D Studio</h1>
    <p>أدخل <strong>رمز الاقتران (6 أرقام)</strong> الظاهر داخل لوحة الذكاء AI في تطبيق Paradox على التابلت للسماح لـ Gemini بالتحكم في المشروع والوسائط.</p>
    <div class="status">${escapeHtml(statusText)}</div>
    ${errorMessage ? `<div class="err">${escapeHtml(errorMessage)}</div>` : ''}
    <form method="POST" action="/oauth/authorize">
      <input type="hidden" name="client_id" value="${escapeHtml(clientId)}" />
      <input type="hidden" name="redirect_uri" value="${escapeHtml(redirectUri)}" />
      <input type="hidden" name="response_type" value="${escapeHtml(responseType)}" />
      <input type="hidden" name="state" value="${escapeHtml(state)}" />
      <input type="hidden" name="code_challenge" value="${escapeHtml(codeChallenge)}" />
      <input type="hidden" name="code_challenge_method" value="${escapeHtml(codeChallengeMethod)}" />
      <input type="hidden" name="scope" value="${escapeHtml(scope)}" />
      <input type="hidden" name="resource" value="${escapeHtml(resource)}" />
      <label for="pairing_code">رمز الاقتران / Pairing Code</label>
      <input id="pairing_code" name="pairing_code" type="text" inputmode="numeric" autocomplete="one-time-code" placeholder="000 000" required autofocus />
      <button type="submit">موافقة وربط التطبيق</button>
    </form>
    <div class="meta">Client: ${escapeHtml(clientInfo.clientName)} • OAuth 2.1 + PKCE</div>
  </div>
</body>
</html>`;

    return { status, html };
  }

  handleAuthorizeSubmit(params) {
    const clientId = String(params.client_id || '');
    const redirectUri = String(params.redirect_uri || '');
    const responseType = String(params.response_type || 'code');
    const state = String(params.state || '');
    const codeChallenge = String(params.code_challenge || '');
    const codeChallengeMethod = String(params.code_challenge_method || 'S256');
    const scope = String(params.scope || 'mcp:tools mcp:media');
    const rawCode = String(params.pairing_code || '').replace(/[\s-]+/g, '').trim();

    const clientInfo = this._validateClient(clientId, redirectUri);
    if (!clientInfo || responseType !== 'code' || !codeChallenge || codeChallengeMethod !== 'S256') {
      return { status: 400, html: this._errorHtml('Invalid OAuth authorization request') };
    }

    let pairedDeviceId = null;
    const matchedTablet = this.resolveTabletByPairingCode?.(rawCode);
    if (matchedTablet) {
      pairedDeviceId = matchedTablet.deviceId;
    } else if (this.ownerPin && rawCode.length === this.ownerPin.length) {
      const a = Buffer.from(rawCode, 'utf8');
      const b = Buffer.from(this.ownerPin, 'utf8');
      if (crypto.timingSafeEqual(a, b)) {
        pairedDeviceId = 'any';
      }
    }

    if (!pairedDeviceId) {
      return this.renderAuthorizePage(params, {
        status: 400,
        errorMessage: 'رمز الاقتران غير صحيح أو أن التابلت غير متصل بالسحابة حالياً.',
      });
    }

    const nowSec = Math.floor(Date.now() / 1000);
    const authCode = signCompactPayload(
      {
        t: 'auth_code',
        jti: crypto.randomBytes(12).toString('base64url'),
        clientId,
        redirectUri,
        codeChallenge,
        deviceId: pairedDeviceId,
        scope,
        iat: nowSec,
        exp: nowSec + 300,
      },
      this.signingSecret,
    );

    const redirectTarget = new URL(redirectUri);
    redirectTarget.searchParams.set('code', authCode);
    if (state) {
      redirectTarget.searchParams.set('state', state);
    }

    return {
      status: 302,
      location: redirectTarget.toString(),
    };
  }

  handleToken(body, headers = {}) {
    const grantType = String(body?.grant_type || '');

    // Extract client credentials from Authorization: Basic or request body.
    let clientId = String(body?.client_id || '');
    let clientSecret = String(body?.client_secret || '');
    const authHeader = String(headers.authorization || headers.Authorization || '');
    if (authHeader.startsWith('Basic ')) {
      try {
        const decoded = Buffer.from(authHeader.slice(6).trim(), 'base64').toString('utf8');
        const sep = decoded.indexOf(':');
        if (sep !== -1) {
          clientId = decodeURIComponent(decoded.slice(0, sep));
          clientSecret = decodeURIComponent(decoded.slice(sep + 1));
        }
      } catch (_) {}
    }

    this._pruneUsedCodes();

    if (grantType === 'authorization_code') {
      const code = String(body?.code || '');
      const redirectUri = String(body?.redirect_uri || '');
      const codeVerifier = String(body?.code_verifier || '');

      const codePayload = verifyCompactPayload(code, this.signingSecret);
      if (!codePayload || codePayload.t !== 'auth_code') {
        return { status: 400, body: { error: 'invalid_grant', error_description: 'Invalid or expired authorization code' } };
      }

      if (this._usedAuthCodes.has(codePayload.jti)) {
        return { status: 400, body: { error: 'invalid_grant', error_description: 'Authorization code already used' } };
      }

      const resolvedClientId = clientId || codePayload.clientId;
      const clientInfo = this._validateClient(resolvedClientId, redirectUri || codePayload.redirectUri);
      if (!clientInfo || resolvedClientId !== codePayload.clientId) {
        return { status: 400, body: { error: 'invalid_client', error_description: 'Client mismatch' } };
      }
      if (!this._verifyClientSecret(clientInfo, clientSecret)) {
        return { status: 401, body: { error: 'invalid_client', error_description: 'Invalid client_secret' } };
      }
      if (redirectUri && redirectUri !== codePayload.redirectUri) {
        return { status: 400, body: { error: 'invalid_grant', error_description: 'redirect_uri mismatch' } };
      }

      if (!codeVerifier) {
        return { status: 400, body: { error: 'invalid_grant', error_description: 'code_verifier is required' } };
      }
      const computedChallenge = crypto
        .createHash('sha256')
        .update(codeVerifier)
        .digest('base64url');
      if (computedChallenge !== codePayload.codeChallenge) {
        return { status: 400, body: { error: 'invalid_grant', error_description: 'PKCE code_verifier mismatch' } };
      }

      this._usedAuthCodes.set(codePayload.jti, codePayload.exp || Math.floor(Date.now() / 1000) + 300);
      return {
        status: 200,
        body: this._issueTokenPair({
          clientId: resolvedClientId,
          deviceId: codePayload.deviceId,
          scope: codePayload.scope || 'mcp:tools mcp:media',
        }),
      };
    }

    if (grantType === 'refresh_token') {
      const refreshToken = String(body?.refresh_token || '');
      const refreshPayload = verifyCompactPayload(refreshToken, this.signingSecret);
      if (!refreshPayload || refreshPayload.t !== 'refresh') {
        return { status: 400, body: { error: 'invalid_grant', error_description: 'Invalid or expired refresh_token' } };
      }
      const resolvedClientId = clientId || refreshPayload.clientId;
      const clientInfo = this._validateClient(resolvedClientId);
      if (!clientInfo || resolvedClientId !== refreshPayload.clientId) {
        return { status: 400, body: { error: 'invalid_client', error_description: 'Client mismatch' } };
      }
      if (!this._verifyClientSecret(clientInfo, clientSecret)) {
        return { status: 401, body: { error: 'invalid_client', error_description: 'Invalid client_secret' } };
      }

      return {
        status: 200,
        body: this._issueTokenPair({
          clientId: resolvedClientId,
          deviceId: refreshPayload.deviceId,
          scope: refreshPayload.scope || 'mcp:tools mcp:media',
        }),
      };
    }

    return {
      status: 400,
      body: {
        error: 'unsupported_grant_type',
        error_description: 'Supported grant_type values: authorization_code, refresh_token',
      },
    };
  }

  _issueTokenPair({ clientId, deviceId, scope }) {
    const nowSec = Math.floor(Date.now() / 1000);
    const accessToken = signCompactPayload(
      {
        t: 'access',
        clientId,
        deviceId,
        scope,
        iat: nowSec,
        exp: nowSec + 3600,
      },
      this.signingSecret,
    );
    const refreshToken = signCompactPayload(
      {
        t: 'refresh',
        clientId,
        deviceId,
        scope,
        iat: nowSec,
        exp: nowSec + 30 * 24 * 3600,
      },
      this.signingSecret,
    );
    return {
      access_token: accessToken,
      token_type: 'Bearer',
      expires_in: 3600,
      refresh_token: refreshToken,
      scope,
    };
  }

  verifyAccessToken(authHeader) {
    if (typeof authHeader !== 'string' || !authHeader.startsWith('Bearer ')) {
      return null;
    }
    const token = authHeader.slice(7).trim();
    const payload = verifyCompactPayload(token, this.signingSecret);
    if (!payload || payload.t !== 'access') return null;
    return {
      clientId: payload.clientId,
      deviceId: payload.deviceId || 'any',
      scope: payload.scope || 'mcp:tools mcp:media',
    };
  }

  issueTabletToken(deviceId) {
    const nowSec = Math.floor(Date.now() / 1000);
    return signCompactPayload(
      {
        t: 'tablet',
        deviceId,
        iat: nowSec,
        exp: nowSec + 24 * 3600,
      },
      this.signingSecret,
    );
  }

  verifyTabletToken(authHeader) {
    if (typeof authHeader !== 'string' || !authHeader.startsWith('Bearer ')) {
      return null;
    }
    const token = authHeader.slice(7).trim();
    const payload = verifyCompactPayload(token, this.signingSecret);
    if (!payload || payload.t !== 'tablet') return null;
    return { deviceId: payload.deviceId };
  }

  _pruneUsedCodes() {
    const nowSec = Math.floor(Date.now() / 1000);
    for (const [jti, exp] of this._usedAuthCodes.entries()) {
      if (nowSec > exp) this._usedAuthCodes.delete(jti);
    }
  }

  _errorHtml(message) {
    return `<!doctype html><html><body style="background:#000;color:#fff;font-family:sans-serif;padding:40px"><h2>OAuth Error</h2><p>${escapeHtml(message)}</p></body></html>`;
  }
}
