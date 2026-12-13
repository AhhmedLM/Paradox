import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

export class WsClient extends EventEmitter {
  constructor(socket, { maxPayloadBytes = 25 * 1024 * 1024, pingIntervalMs = 25000 } = {}) {
    super();
    this.socket = socket;
    this.maxPayloadBytes = maxPayloadBytes;
    this.closed = false;
    this._buffer = Buffer.alloc(0);
    this._fragOpcode = null;
    this._fragChunks = [];
    this._fragBytes = 0;

    socket.setNoDelay(true);

    this._pingTimer =
      pingIntervalMs > 0
        ? setInterval(() => {
            if (!this.closed) {
              this.ping();
            }
          }, pingIntervalMs)
        : null;
    if (this._pingTimer?.unref) {
      this._pingTimer.unref();
    }

    socket.on('data', (chunk) => this._onData(chunk));
    socket.on('error', (err) => {
      this._cleanup(1006, err.message || 'socket_error');
      if (this.listenerCount('error') > 0) {
        this.emit('error', err);
      }
    });
    socket.on('close', () => {
      this._cleanup(1000, 'socket_closed');
    });
  }

  get isOpen() {
    return !this.closed && this.socket.writable;
  }

  sendText(text) {
    const payload = Buffer.from(String(text), 'utf8');
    return this._sendFrame(0x1, payload);
  }

  sendJson(value) {
    return this.sendText(JSON.stringify(value));
  }

  sendBinary(buffer) {
    const payload = Buffer.isBuffer(buffer) ? buffer : Buffer.from(buffer);
    return this._sendFrame(0x2, payload);
  }

  ping(payload = Buffer.alloc(0)) {
    return this._sendFrame(0x9, Buffer.isBuffer(payload) ? payload : Buffer.from(payload));
  }

  close(code = 1000, reason = '') {
    if (this.closed) return;
    const reasonBuf = reason ? Buffer.from(reason, 'utf8') : Buffer.alloc(0);
    const body = Buffer.alloc(2 + reasonBuf.length);
    body.writeUInt16BE(code, 0);
    if (reasonBuf.length > 0) {
      reasonBuf.copy(body, 2);
    }
    this._sendFrame(0x8, body);
    this._cleanup(code, reason);
    try {
      this.socket.end();
    } catch (_) {}
  }

  _ingestInitial(head) {
    if (head && head.length > 0) {
      this._onData(head);
    }
  }

  _sendFrame(opcode, payload) {
    if (this.closed || !this.socket.writable) return false;
    const len = payload.length;
    let header;
    if (len < 126) {
      header = Buffer.allocUnsafe(2);
      header[0] = 0x80 | (opcode & 0x0f);
      header[1] = len;
    } else if (len <= 0xffff) {
      header = Buffer.allocUnsafe(4);
      header[0] = 0x80 | (opcode & 0x0f);
      header[1] = 126;
      header.writeUInt16BE(len, 2);
    } else {
      header = Buffer.allocUnsafe(10);
      header[0] = 0x80 | (opcode & 0x0f);
      header[1] = 127;
      header.writeBigUInt64BE(BigInt(len), 2);
    }
    try {
      this.socket.write(Buffer.concat([header, payload]));
      return true;
    } catch (_) {
      return false;
    }
  }

  _onData(chunk) {
    if (this.closed) return;
    this._buffer = this._buffer.length === 0 ? chunk : Buffer.concat([this._buffer, chunk]);

    while (this._buffer.length >= 2) {
      const b0 = this._buffer[0];
      const b1 = this._buffer[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;
      let offset = 2;

      if (payloadLen === 126) {
        if (this._buffer.length < offset + 2) return;
        payloadLen = this._buffer.readUInt16BE(offset);
        offset += 2;
      } else if (payloadLen === 127) {
        if (this._buffer.length < offset + 8) return;
        const bigLen = this._buffer.readBigUInt64BE(offset);
        if (bigLen > BigInt(this.maxPayloadBytes)) {
          this.close(1009, 'Message too large');
          this.socket.destroy();
          return;
        }
        payloadLen = Number(bigLen);
        offset += 8;
      }

      if (payloadLen > this.maxPayloadBytes) {
        this.close(1009, 'Message too large');
        this.socket.destroy();
        return;
      }

      let maskKey = null;
      if (masked) {
        if (this._buffer.length < offset + 4) return;
        maskKey = this._buffer.subarray(offset, offset + 4);
        offset += 4;
      } else {
        // RFC 6455: client-to-server frames must be masked.
        this.close(1002, 'Unmasked client frame');
        this.socket.destroy();
        return;
      }

      if (this._buffer.length < offset + payloadLen) return;

      const rawPayload = Buffer.from(this._buffer.subarray(offset, offset + payloadLen));
      this._buffer = this._buffer.subarray(offset + payloadLen);

      if (maskKey) {
        for (let i = 0; i < rawPayload.length; i++) {
          rawPayload[i] ^= maskKey[i & 3];
        }
      }

      // Control frames (opcode >= 0x8)
      if (opcode >= 0x8) {
        if (!fin || payloadLen > 125) {
          this.close(1002, 'Invalid control frame');
          this.socket.destroy();
          return;
        }
        if (opcode === 0x8) {
          const code = rawPayload.length >= 2 ? rawPayload.readUInt16BE(0) : 1000;
          const reason = rawPayload.length > 2 ? rawPayload.subarray(2).toString('utf8') : '';
          this._sendFrame(0x8, rawPayload.subarray(0, 2));
          this._cleanup(code, reason);
          this.socket.destroy();
          return;
        }
        if (opcode === 0x9) {
          this._sendFrame(0xa, rawPayload);
          continue;
        }
        if (opcode === 0xa) {
          this.emit('pong', rawPayload);
          continue;
        }
        continue;
      }

      // Data frames
      if (opcode === 0x1 || opcode === 0x2) {
        if (this._fragOpcode !== null) {
          this.close(1002, 'Unexpected new data frame during fragmentation');
          this.socket.destroy();
          return;
        }
        if (fin) {
          this._dispatchDataFrame(opcode, rawPayload);
        } else {
          this._fragOpcode = opcode;
          this._fragChunks = [rawPayload];
          this._fragBytes = rawPayload.length;
        }
      } else if (opcode === 0x0) {
        if (this._fragOpcode === null) {
          this.close(1002, 'Unexpected continuation frame');
          this.socket.destroy();
          return;
        }
        this._fragBytes += rawPayload.length;
        if (this._fragBytes > this.maxPayloadBytes) {
          this.close(1009, 'Fragmented message too large');
          this.socket.destroy();
          return;
        }
        this._fragChunks.push(rawPayload);
        if (fin) {
          const full = Buffer.concat(this._fragChunks);
          const fullOpcode = this._fragOpcode;
          this._fragOpcode = null;
          this._fragChunks = [];
          this._fragBytes = 0;
          this._dispatchDataFrame(fullOpcode, full);
        }
      } else {
        this.close(1002, 'Unsupported opcode');
        this.socket.destroy();
        return;
      }
    }
  }

  _dispatchDataFrame(opcode, payload) {
    if (opcode === 0x1) {
      this.emit('message', payload.toString('utf8'), false);
    } else {
      this.emit('message', payload, true);
    }
  }

  _cleanup(code, reason) {
    if (this.closed) return;
    this.closed = true;
    if (this._pingTimer) {
      clearInterval(this._pingTimer);
      this._pingTimer = null;
    }
    this._buffer = Buffer.alloc(0);
    this._fragChunks = [];
    this.emit('close', code, reason);
  }
}

export class WsServer extends EventEmitter {
  constructor({ path = '/ws/tablet', maxPayloadBytes = 25 * 1024 * 1024, pingIntervalMs = 25000 } = {}) {
    super();
    this.path = path;
    this.maxPayloadBytes = maxPayloadBytes;
    this.pingIntervalMs = pingIntervalMs;
    this.clients = new Set();
  }

  attach(httpServer) {
    httpServer.on('upgrade', (req, socket, head) => {
      const url = new URL(req.url || '/', 'http://localhost');
      if (url.pathname !== this.path) {
        socket.write('HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n');
        socket.destroy();
        return;
      }

      const upgrade = (req.headers.upgrade || '').toLowerCase();
      const wsKey = req.headers['sec-websocket-key'];
      if (upgrade !== 'websocket' || typeof wsKey !== 'string' || !wsKey) {
        socket.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
        socket.destroy();
        return;
      }

      const accept = crypto
        .createHash('sha1')
        .update(`${wsKey.trim()}${WS_GUID}`)
        .digest('base64');

      const responseHeaders = [
        'HTTP/1.1 101 Switching Protocols',
        'Upgrade: websocket',
        'Connection: Upgrade',
        `Sec-WebSocket-Accept: ${accept}`,
        '',
        '',
      ].join('\r\n');

      socket.write(responseHeaders);

      const client = new WsClient(socket, {
        maxPayloadBytes: this.maxPayloadBytes,
        pingIntervalMs: this.pingIntervalMs,
      });
      this.clients.add(client);
      client.on('close', () => {
        this.clients.delete(client);
      });

      this.emit('connection', client, req, url);
      client._ingestInitial(head);
    });
  }

  closeAll(code = 1001, reason = 'Server shutting down') {
    for (const client of Array.from(this.clients)) {
      client.close(code, reason);
    }
    this.clients.clear();
  }
}
