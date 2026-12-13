import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';

export class MediaStore {
  constructor({
    mediaDir = '/tmp/paradox_media',
    signingSecret,
    ttlSeconds = 21600,
    maxFileBytes = 25 * 1024 * 1024,
    maxCacheBytes = 256 * 1024 * 1024,
    gcsBucket = process.env.GCS_BUCKET || '',
  } = {}) {
    if (!signingSecret) {
      throw new Error('MediaStore requires signingSecret');
    }
    this.mediaDir = mediaDir;
    this.signingSecret = signingSecret;
    this.ttlSeconds = ttlSeconds;
    this.maxFileBytes = maxFileBytes;
    this.maxCacheBytes = maxCacheBytes;
    this.gcsBucket = gcsBucket.trim();
    this._gcsToken = null;
    this._gcsTokenExpiryMs = 0;
  }

  get usesGcs() {
    return this.gcsBucket.length > 0;
  }

  createSignature(mediaId, expSeconds) {
    return crypto
      .createHmac('sha256', this.signingSecret)
      .update(`${mediaId}:${expSeconds}`)
      .digest('base64url');
  }

  verifySignature(mediaId, expStr, sig) {
    if (!mediaId || !/^[A-Za-z0-9_-]{8,64}$/.test(mediaId)) return false;
    if (typeof expStr !== 'string' || typeof sig !== 'string' || !sig) return false;
    const exp = Number.parseInt(expStr, 10);
    if (!Number.isFinite(exp) || String(exp) !== expStr.trim()) return false;
    const nowSec = Math.floor(Date.now() / 1000);
    if (nowSec > exp) return false;

    const expected = this.createSignature(mediaId, exp);
    const a = Buffer.from(sig, 'utf8');
    const b = Buffer.from(expected, 'utf8');
    if (a.length !== b.length) return false;
    return crypto.timingSafeEqual(a, b);
  }

  async save({ buffer, filename = 'media.bin', mimeType = 'application/octet-stream', publicBaseUrl }) {
    const data = Buffer.isBuffer(buffer) ? buffer : Buffer.from(buffer);
    if (data.length === 0) {
      const err = new Error('Empty media payload');
      err.statusCode = 400;
      throw err;
    }
    if (data.length > this.maxFileBytes) {
      const err = new Error(`Media payload exceeds max size (${this.maxFileBytes} bytes)`);
      err.statusCode = 413;
      throw err;
    }

    const mediaId = crypto.randomBytes(16).toString('base64url');
    const cleanFilename = path.basename(filename || 'media.bin').replace(/[^A-Za-z0-9._-]/g, '_') || 'media.bin';
    const cleanMime = String(mimeType || 'application/octet-stream').split(';')[0].trim();
    const nowSec = Math.floor(Date.now() / 1000);
    const exp = nowSec + this.ttlSeconds;

    const meta = {
      mediaId,
      filename: cleanFilename,
      mimeType: cleanMime,
      sizeBytes: data.length,
      createdAt: nowSec,
      expiresAt: exp,
    };

    if (this.usesGcs) {
      await this._saveToGcs(mediaId, data, meta);
    } else {
      await this._saveToDisk(mediaId, data, meta);
    }

    const base = String(publicBaseUrl || '').replace(/\/+$/, '');
    const sig = this.createSignature(mediaId, exp);
    const url = `${base}/media/${mediaId}?exp=${exp}&sig=${encodeURIComponent(sig)}`;

    return {
      mediaId,
      url,
      mimeType: cleanMime,
      filename: cleanFilename,
      sizeBytes: data.length,
      expiresAt: new Date(exp * 1000).toISOString(),
    };
  }

  async get(mediaId) {
    if (!mediaId || !/^[A-Za-z0-9_-]{8,64}$/.test(mediaId)) {
      return null;
    }
    if (this.usesGcs) {
      return this._getFromGcs(mediaId);
    }
    return this._getFromDisk(mediaId);
  }

  async cleanupExpired() {
    if (this.usesGcs) return 0;
    let entries;
    try {
      entries = await fs.readdir(this.mediaDir);
    } catch (_) {
      return 0;
    }
    const nowSec = Math.floor(Date.now() / 1000);
    let removed = 0;
    for (const entry of entries) {
      if (!entry.endsWith('.meta.json')) continue;
      const metaPath = path.join(this.mediaDir, entry);
      const id = entry.slice(0, -'.meta.json'.length);
      const binPath = path.join(this.mediaDir, `${id}.bin`);
      try {
        const meta = JSON.parse(await fs.readFile(metaPath, 'utf8'));
        if (typeof meta.expiresAt === 'number' && nowSec > meta.expiresAt) {
          await fs.rm(metaPath, { force: true });
          await fs.rm(binPath, { force: true });
          removed++;
        }
      } catch (_) {
        await fs.rm(metaPath, { force: true });
        await fs.rm(binPath, { force: true });
      }
    }
    return removed;
  }

  async _saveToDisk(mediaId, data, meta) {
    await fs.mkdir(this.mediaDir, { recursive: true });
    const binPath = path.join(this.mediaDir, `${mediaId}.bin`);
    const metaPath = path.join(this.mediaDir, `${mediaId}.meta.json`);
    await fs.writeFile(binPath, data);
    await fs.writeFile(metaPath, JSON.stringify(meta));
    await this._enforceDiskBudget();
  }

  async _getFromDisk(mediaId) {
    const binPath = path.join(this.mediaDir, `${mediaId}.bin`);
    const metaPath = path.join(this.mediaDir, `${mediaId}.meta.json`);
    try {
      const [metaRaw, buffer] = await Promise.all([
        fs.readFile(metaPath, 'utf8'),
        fs.readFile(binPath),
      ]);
      const meta = JSON.parse(metaRaw);
      const nowSec = Math.floor(Date.now() / 1000);
      if (typeof meta.expiresAt === 'number' && nowSec > meta.expiresAt) {
        await fs.rm(metaPath, { force: true });
        await fs.rm(binPath, { force: true });
        return null;
      }
      return {
        buffer,
        mimeType: meta.mimeType || 'application/octet-stream',
        filename: meta.filename || 'media.bin',
        sizeBytes: buffer.length,
      };
    } catch (_) {
      return null;
    }
  }

  async _enforceDiskBudget() {
    let entries;
    try {
      entries = await fs.readdir(this.mediaDir);
    } catch (_) {
      return;
    }
    const items = [];
    let totalBytes = 0;
    for (const entry of entries) {
      if (!entry.endsWith('.meta.json')) continue;
      const id = entry.slice(0, -'.meta.json'.length);
      const metaPath = path.join(this.mediaDir, entry);
      const binPath = path.join(this.mediaDir, `${id}.bin`);
      try {
        const meta = JSON.parse(await fs.readFile(metaPath, 'utf8'));
        const size = Number(meta.sizeBytes) || 0;
        totalBytes += size;
        items.push({ id, createdAt: Number(meta.createdAt) || 0, size, metaPath, binPath });
      } catch (_) {}
    }
    if (totalBytes <= this.maxCacheBytes) return;
    items.sort((a, b) => a.createdAt - b.createdAt);
    for (const item of items) {
      if (totalBytes <= this.maxCacheBytes) break;
      await fs.rm(item.metaPath, { force: true });
      await fs.rm(item.binPath, { force: true });
      totalBytes -= item.size;
    }
  }

  async _getGcsAccessToken() {
    const now = Date.now();
    if (this._gcsToken && now < this._gcsTokenExpiryMs - 30000) {
      return this._gcsToken;
    }
    const res = await fetch(
      'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token',
      {
        headers: { 'Metadata-Flavor': 'Google' },
      },
    );
    if (!res.ok) {
      throw new Error(`Failed to fetch GCE metadata token: ${res.status}`);
    }
    const body = await res.json();
    this._gcsToken = body.access_token;
    this._gcsTokenExpiryMs = now + (Number(body.expires_in) || 300) * 1000;
    return this._gcsToken;
  }

  async _saveToGcs(mediaId, data, meta) {
    const token = await this._getGcsAccessToken();
    const bucket = encodeURIComponent(this.gcsBucket);
    const dataName = encodeURIComponent(`paradox/${mediaId}`);
    const metaName = encodeURIComponent(`paradox/${mediaId}.meta.json`);

    const [dataRes, metaRes] = await Promise.all([
      fetch(`https://storage.googleapis.com/upload/storage/v1/b/${bucket}/o?uploadType=media&name=${dataName}`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': meta.mimeType,
        },
        body: data,
      }),
      fetch(`https://storage.googleapis.com/upload/storage/v1/b/${bucket}/o?uploadType=media&name=${metaName}`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(meta),
      }),
    ]);

    if (!dataRes.ok || !metaRes.ok) {
      throw new Error(`GCS upload failed (${dataRes.status}/${metaRes.status})`);
    }
  }

  async _getFromGcs(mediaId) {
    const token = await this._getGcsAccessToken();
    const bucket = encodeURIComponent(this.gcsBucket);
    const dataName = encodeURIComponent(`paradox/${mediaId}`);
    const metaName = encodeURIComponent(`paradox/${mediaId}.meta.json`);

    const metaRes = await fetch(
      `https://storage.googleapis.com/storage/v1/b/${bucket}/o/${metaName}?alt=media`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (!metaRes.ok) return null;
    const meta = await metaRes.json();

    const nowSec = Math.floor(Date.now() / 1000);
    if (typeof meta.expiresAt === 'number' && nowSec > meta.expiresAt) {
      return null;
    }

    const dataRes = await fetch(
      `https://storage.googleapis.com/storage/v1/b/${bucket}/o/${dataName}?alt=media`,
      { headers: { Authorization: `Bearer ${token}` } },
    );
    if (!dataRes.ok) return null;
    const arrayBuf = await dataRes.arrayBuffer();
    const buffer = Buffer.from(arrayBuf);
    return {
      buffer,
      mimeType: meta.mimeType || 'application/octet-stream',
      filename: meta.filename || 'media.bin',
      sizeBytes: buffer.length,
    };
  }
}
