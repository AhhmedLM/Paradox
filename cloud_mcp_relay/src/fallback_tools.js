export const FALLBACK_TOOLS = [
  {
    name: 'get_project_state',
    description:
      'Read the complete Paradox 2.5D project JSON including layers, 2.5D camera, smooth curves, assets, audio tracks, and optionally evaluated world transforms at a timestamp.',
    inputSchema: {
      type: 'object',
      properties: {
        evaluateAt: { type: 'number' },
        includeEmbeddedBytes: { type: 'boolean' },
      },
    },
  },
  {
    name: 'render_preview_frame',
    description:
      'Render the current 2.5D Paradox stage at a given timestamp as an image (MCP ImageContent + optional cloud URL) so you can visually inspect layers, depth parallax, and composition.',
    inputSchema: {
      type: 'object',
      properties: {
        time: { type: 'number', description: 'Timestamp in seconds (defaults to current playhead).' },
        scale: { type: 'number', description: 'Render scale 0.15..1.0 (default 0.5).' },
        uploadToCloud: { type: 'boolean', description: 'Also upload PNG to Cloud Run media storage and include signed URL.' },
      },
    },
  },
  {
    name: 'get_asset_preview',
    description:
      'Inspect a specific image or audio asset visually (resized PNG ImageContent) or via audio beat/waveform summary without bloating JSON.',
    inputSchema: {
      type: 'object',
      required: ['assetId'],
      properties: {
        assetId: { type: 'string' },
        maxSize: { type: 'integer', description: 'Max image preview dimension in px (default 512).' },
      },
    },
  },
  {
    name: 'get_asset_media_url',
    description:
      'Upload full-resolution image or audio binary of an asset to Cloud Run temporary storage and return a signed HTTPS URL (plus optional inline MCP audio for short clips).',
    inputSchema: {
      type: 'object',
      required: ['assetId'],
      properties: {
        assetId: { type: 'string' },
        includeInlineAudio: { type: 'boolean' },
      },
    },
  },
  {
    name: 'import_asset_from_url',
    description:
      'Download an image or audio file from an HTTPS URL into Paradox tablet local storage without embedding Base64 in JSON, and optionally add it to the stage/timeline.',
    inputSchema: {
      type: 'object',
      required: ['url', 'name'],
      properties: {
        url: { type: 'string' },
        name: { type: 'string' },
        type: { type: 'string', enum: ['image', 'audio'] },
        id: { type: 'string' },
        addToScene: { type: 'boolean' },
        x: { type: 'number' },
        y: { type: 'number' },
        z: { type: 'number' },
        startTime: { type: 'number' },
      },
    },
  },
  {
    name: 'analyze_audio_beats',
    description:
      'Extract timestamped audio beat & accent peaks from an audio asset waveform for zero-bandwidth keyframe synchronization.',
    inputSchema: {
      type: 'object',
      required: ['assetId'],
      properties: {
        assetId: { type: 'string' },
        sensitivity: { type: 'number' },
      },
    },
  },
  {
    name: 'add_layer',
    description: 'Add a new 2.5D image layer with Z-depth, optional parent layer, and initial transform.',
    inputSchema: {
      type: 'object',
      required: ['name'],
      properties: {
        id: { type: 'string' },
        name: { type: 'string' },
        assetId: { type: 'string' },
        proceduralPreset: { type: 'string' },
        x: { type: 'number' },
        y: { type: 'number' },
        z: { type: 'number' },
      },
    },
  },
  {
    name: 'set_keyframe',
    description: 'Add or update a smooth Cubic Bézier keyframe on any layer property.',
    inputSchema: {
      type: 'object',
      required: ['layerId', 'property', 'time', 'value'],
      properties: {
        layerId: { type: 'string' },
        property: { type: 'string' },
        time: { type: 'number' },
        value: { type: 'number' },
      },
    },
  },
  {
    name: 'batch',
    description: 'Execute multiple Paradox commands atomically as a single undoable transaction.',
    inputSchema: {
      type: 'object',
      required: ['commands'],
      properties: {
        label: { type: 'string' },
        commands: { type: 'array' },
      },
    },
  },
];
