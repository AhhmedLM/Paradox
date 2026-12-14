/// Machine-readable command & MCP tool schema catalogue for Paradox AI agents.
class ParadoxCommandSchema {
  const ParadoxCommandSchema._();

  static const String protocolVersion = '2025-03-26';
  static const String serverName = 'paradox-25d-studio';
  static const String serverVersion = '1.4.2';

  static const Map<String, dynamic> _shotIdProp = {
    'type': 'string',
    'description':
        'Optional Shot ID to target that shot\'s internal timeline (defaults to the active open shot, or master scene when omitted).',
  };

  /// Returns MCP-compatible tool descriptors for every Paradox command.
  static List<Map<String, dynamic>> mcpTools() => [
        _tool(
          name: 'get_project_state',
          description:
              'Read the complete Paradox 2.5D project JSON including shots (with internal nested timelines), layers, 2.5D camera, smooth curves, assets, audio tracks, activeShotId, and optional evaluated world transforms.',
          properties: {
            'evaluateAt': {
              'type': 'number',
              'description': 'Optional timestamp in seconds to also return evaluated 2.5D world transforms.',
            },
            'shotId': _shotIdProp,
            'includeEmbeddedBytes': {
              'type': 'boolean',
              'description': 'Whether to include base64 embedded asset payloads (default false).',
            },
          },
        ),
        _tool(
          name: 'add_shot',
          description:
              'Create a new self-contained Shot container on the master timeline with its own internal camera, layers, and audio timeline.',
          properties: {
            'id': {'type': 'string'},
            'name': {'type': 'string'},
            'startTime': {'type': 'number'},
            'duration': {'type': 'number', 'minimum': 0.25},
            'trimStart': {'type': 'number', 'minimum': 0.0},
            'accentColor': {'type': 'integer'},
            'backgroundColor': {'type': 'integer'},
            'withStarterLayer': {'type': 'boolean'},
          },
        ),
        _tool(
          name: 'update_shot',
          description:
              'Modify a Shot\'s startTime, duration, trimStart, name, visibility, lock, accentColor, or backgroundColor.',
          required: ['shotId'],
          properties: {
            'shotId': {'type': 'string'},
            'name': {'type': 'string'},
            'startTime': {'type': 'number'},
            'duration': {'type': 'number'},
            'trimStart': {'type': 'number'},
            'visible': {'type': 'boolean'},
            'locked': {'type': 'boolean'},
            'accentColor': {'type': 'integer'},
            'backgroundColor': {'type': 'integer'},
            'clearBackground': {'type': 'boolean'},
            'fitDurationToContent': {'type': 'boolean'},
          },
        ),
        _tool(
          name: 'delete_shot',
          description: 'Remove a Shot and its internal timeline from the master project.',
          required: ['shotId'],
          properties: {
            'shotId': {'type': 'string'},
          },
        ),
        _tool(
          name: 'duplicate_shot',
          description:
              'Deep-clone a Shot (including internal layers, keyframes, camera, and audio tracks) right after it or at a target startTime.',
          required: ['shotId'],
          properties: {
            'shotId': {'type': 'string'},
            'name': {'type': 'string'},
            'startTime': {'type': 'number'},
          },
        ),
        _tool(
          name: 'reorder_shot',
          description: 'Reorder a Shot in the project shots list and optionally chain shot startTimes sequentially.',
          required: ['shotId', 'newIndex'],
          properties: {
            'shotId': {'type': 'string'},
            'newIndex': {'type': 'integer'},
            'autoChainTimes': {'type': 'boolean'},
          },
        ),
        _tool(
          name: 'pack_layers_into_shot',
          description:
              'Pack master scene layers (and optionally the master camera) into a self-contained Shot with local normalized timestamps.',
          properties: {
            'name': {'type': 'string'},
            'layerIds': {
              'type': 'array',
              'items': {'type': 'string'},
            },
            'includeCamera': {'type': 'boolean'},
            'startTime': {'type': 'number'},
          },
        ),
        _tool(
          name: 'split_shot',
          description: 'Split a Shot at a master timeline timestamp into two sequential shots preserving internal trim offset.',
          required: ['shotId', 'time'],
          properties: {
            'shotId': {'type': 'string'},
            'time': {'type': 'number'},
          },
        ),
        _tool(
          name: 'enter_shot',
          description:
              'Open a Shot\'s internal timeline in the active editor session so subsequent UI/layer/camera/audio commands target that Shot.',
          required: ['shotId'],
          properties: {
            'shotId': {'type': 'string'},
          },
        ),
        _tool(
          name: 'exit_shot',
          description: 'Return from editing a Shot back to the master project timeline.',
          properties: {},
        ),
        _tool(
          name: 'update_project',
          description: 'Update stage dimensions, FPS, duration, name, or background color.',
          properties: {
            'name': {'type': 'string'},
            'description': {'type': 'string'},
            'duration': {'type': 'number', 'minimum': 1.0, 'maximum': 600.0},
            'fps': {'type': 'integer', 'minimum': 12, 'maximum': 120},
            'stageWidth': {'type': 'integer'},
            'stageHeight': {'type': 'integer'},
            'backgroundColor': {'type': 'integer'},
          },
        ),
        _tool(
          name: 'add_asset',
          description: 'Register an image or audio asset (procedural preset, local file path, or embedded base64).',
          required: ['name', 'type'],
          properties: {
            'id': {'type': 'string'},
            'name': {'type': 'string'},
            'type': {'type': 'string', 'enum': ['image', 'audio']},
            'proceduralPreset': {
              'type': 'string',
              'description': 'Image presets: nebula_sky, glowing_moon, distant_mountains, geometric_arch, luminous_glider, energy_halo, foreground_silhouette, floating_crystal, neon_rings, cloud_veil. Audio presets: ambient_pad_wav, cinematic_pulse_wav.',
            },
            'filePath': {'type': 'string'},
            'remoteUrl': {'type': 'string'},
            'mimeType': {'type': 'string'},
            'sizeBytes': {'type': 'integer'},
            'embeddedBase64': {'type': 'string'},
            'durationSeconds': {'type': 'number'},
          },
        ),
        _tool(
          name: 'render_preview_frame',
          description:
              'Render the current 2.5D Paradox stage (or a specific Shot when shotId is given) at a timestamp as a PNG image.',
          properties: {
            'time': {
              'type': 'number',
              'description': 'Timestamp in seconds (defaults to current playhead).',
            },
            'shotId': _shotIdProp,
            'scale': {
              'type': 'number',
              'description': 'Render scale 0.15..1.0 (default 0.5).',
            },
            'uploadToCloud': {
              'type': 'boolean',
              'description': 'Also upload PNG to Cloud Run media storage and return a signed HTTPS URL.',
            },
          },
        ),
        _tool(
          name: 'get_asset_preview',
          description:
              'Inspect a specific image asset visually (resized PNG ImageContent) or an audio asset (beat markers, waveform peaks, and optional signed URL) without bloating JSON.',
          required: ['assetId'],
          properties: {
            'assetId': {'type': 'string'},
            'maxSize': {
              'type': 'integer',
              'description': 'Maximum preview dimension in pixels for images (default 512).',
            },
          },
        ),
        _tool(
          name: 'get_asset_media_url',
          description:
              'Upload the full-resolution image or audio binary of an asset to Cloud Run temporary storage and return a signed HTTPS URL (plus optional inline MCP audio for clips <= 1.5 MB).',
          required: ['assetId'],
          properties: {
            'assetId': {'type': 'string'},
            'includeInlineAudio': {
              'type': 'boolean',
              'description': 'For audio assets <= 1.5 MB, also include standard MCP AudioContent.',
            },
          },
        ),
        _tool(
          name: 'import_asset_from_url',
          description:
              'Download an image or audio file from an HTTPS/HTTP URL directly onto the tablet without embedding Base64 in JSON, save to ParadoxMedia, extract audio waveform, and optionally add to the scene or a specific Shot.',
          required: ['url', 'name'],
          properties: {
            'url': {'type': 'string'},
            'name': {'type': 'string'},
            'type': {'type': 'string', 'enum': ['image', 'audio']},
            'id': {'type': 'string'},
            'addToScene': {
              'type': 'boolean',
              'description': 'When true, automatically adds an ImageLayer or AudioClip to the scene or target shotId.',
            },
            'shotId': _shotIdProp,
            'x': {'type': 'number'},
            'y': {'type': 'number'},
            'z': {'type': 'number'},
            'startTime': {'type': 'number'},
          },
        ),
        _tool(
          name: 'analyze_audio_beats',
          description:
              'Extract timestamped beat and accent peaks from an audio asset waveform for zero-bandwidth keyframe synchronization.',
          required: ['assetId'],
          properties: {
            'assetId': {'type': 'string'},
            'sensitivity': {
              'type': 'number',
              'description': 'Beat detection sensitivity 0.1..0.95 (default 0.65).',
            },
          },
        ),
        _tool(
          name: 'add_layer',
          description: 'Add a new 2.5D image layer (into master or target shotId) with Z-depth, optional parent layer, and initial transform.',
          required: ['name'],
          properties: {
            'id': {'type': 'string'},
            'shotId': _shotIdProp,
            'name': {'type': 'string'},
            'assetId': {'type': 'string'},
            'proceduralPreset': {'type': 'string'},
            'parentId': {'type': 'string'},
            'width': {'type': 'number'},
            'height': {'type': 'number'},
            'x': {'type': 'number'},
            'y': {'type': 'number'},
            'z': {'type': 'number', 'description': 'Negative Z = background, positive Z = foreground'},
            'scaleX': {'type': 'number'},
            'scaleY': {'type': 'number'},
            'rotX': {'type': 'number'},
            'rotY': {'type': 'number'},
            'rotZ': {'type': 'number'},
            'opacity': {'type': 'number'},
            'startTime': {'type': 'number'},
            'endTime': {'type': 'number'},
          },
        ),
        _tool(
          name: 'update_layer',
          description: 'Modify layer metadata, visibility, lock, span, or base 2.5D transform.',
          required: ['layerId'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
            'name': {'type': 'string'},
            'visible': {'type': 'boolean'},
            'locked': {'type': 'boolean'},
            'orientToPath': {'type': 'boolean'},
            'width': {'type': 'number'},
            'height': {'type': 'number'},
            'startTime': {'type': 'number'},
            'endTime': {'type': 'number'},
            'x': {'type': 'number'},
            'y': {'type': 'number'},
            'z': {'type': 'number'},
            'scaleX': {'type': 'number'},
            'scaleY': {'type': 'number'},
            'rotX': {'type': 'number'},
            'rotY': {'type': 'number'},
            'rotZ': {'type': 'number'},
            'opacity': {'type': 'number'},
          },
        ),
        _tool(
          name: 'delete_layer',
          description: 'Remove an image layer from the scene or Shot.',
          required: ['layerId'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
          },
        ),
        _tool(
          name: 'set_layer_parent',
          description: 'Attach or detach a layer to a parent layer for 2.5D hierarchical animation.',
          required: ['layerId'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
            'parentId': {'type': 'string', 'description': 'Null or omitted to detach from parent.'},
          },
        ),
        _tool(
          name: 'set_keyframe',
          description: 'Add or update a smooth Cubic Bézier keyframe on any layer property (x, y, z, scaleX, scaleY, rotX, rotY, rotZ, opacity).',
          required: ['layerId', 'property', 'time', 'value'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
            'property': {
              'type': 'string',
              'enum': ['x', 'y', 'z', 'scaleX', 'scaleY', 'rotX', 'rotY', 'rotZ', 'opacity'],
            },
            'time': {'type': 'number'},
            'value': {'type': 'number'},
            'easing': {
              'description': 'Preset name (linear, smooth, easeInOut, easeOut, easeIn, cinematic, overshoot, snappy) or {x1,y1,x2,y2}.',
            },
          },
        ),
        _tool(
          name: 'delete_keyframe',
          description: 'Delete a keyframe by time or id on a layer property.',
          required: ['layerId', 'property'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
            'property': {'type': 'string'},
            'time': {'type': 'number'},
            'keyframeId': {'type': 'string'},
          },
        ),
        _tool(
          name: 'set_motion_path',
          description: 'Assign a smooth 3D Cubic Bézier spatial motion path to a layer.',
          required: ['layerId', 'nodes'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
            'orientToPath': {'type': 'boolean'},
            'nodes': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'time': {'type': 'number'},
                  'x': {'type': 'number'},
                  'y': {'type': 'number'},
                  'z': {'type': 'number'},
                  'inHandle': {'type': 'object'},
                  'outHandle': {'type': 'object'},
                  'easing': {},
                },
              },
            },
          },
        ),
        _tool(
          name: 'clear_motion_path',
          description: 'Clear the spatial motion path on a layer.',
          required: ['layerId'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
          },
        ),
        _tool(
          name: 'update_camera',
          description: 'Update 2.5D virtual camera position, zoom, focalLength, or 3D tilt/pan/roll (master or inside shotId).',
          properties: {
            'shotId': _shotIdProp,
            'x': {'type': 'number'},
            'y': {'type': 'number'},
            'z': {'type': 'number'},
            'zoom': {'type': 'number'},
            'focalLength': {'type': 'number'},
            'rotX': {'type': 'number'},
            'rotY': {'type': 'number'},
            'rotZ': {'type': 'number'},
          },
        ),
        _tool(
          name: 'set_camera_keyframe',
          description: 'Animate any 2.5D camera property with Cubic Bézier easing.',
          required: ['property', 'time', 'value'],
          properties: {
            'shotId': _shotIdProp,
            'property': {
              'type': 'string',
              'enum': ['x', 'y', 'z', 'zoom', 'focalLength', 'rotX', 'rotY', 'rotZ'],
            },
            'time': {'type': 'number'},
            'value': {'type': 'number'},
            'easing': {},
          },
        ),
        _tool(
          name: 'add_audio_track',
          description: 'Add an independent audio track to the master timeline or inside a Shot.',
          required: ['name'],
          properties: {
            'id': {'type': 'string'},
            'shotId': _shotIdProp,
            'name': {'type': 'string'},
            'volume': {'type': 'number'},
            'color': {'type': 'integer'},
          },
        ),
        _tool(
          name: 'update_audio_track',
          description: 'Update audio track mute, solo, volume, or name.',
          required: ['trackId'],
          properties: {
            'trackId': {'type': 'string'},
            'shotId': _shotIdProp,
            'name': {'type': 'string'},
            'volume': {'type': 'number'},
            'muted': {'type': 'boolean'},
            'solo': {'type': 'boolean'},
          },
        ),
        _tool(
          name: 'add_audio_clip',
          description: 'Place an audio asset onto an audio track at a specific startTime.',
          required: ['trackId', 'assetId', 'startTime'],
          properties: {
            'trackId': {'type': 'string'},
            'shotId': _shotIdProp,
            'assetId': {'type': 'string'},
            'name': {'type': 'string'},
            'startTime': {'type': 'number'},
            'duration': {'type': 'number'},
            'volume': {'type': 'number'},
            'fadeIn': {'type': 'number'},
            'fadeOut': {'type': 'number'},
          },
        ),
        _tool(
          name: 'update_audio_clip',
          description: 'Reposition, trim, or adjust fade/volume of an existing audio clip.',
          required: ['trackId', 'clipId'],
          properties: {
            'trackId': {'type': 'string'},
            'shotId': _shotIdProp,
            'clipId': {'type': 'string'},
            'startTime': {'type': 'number'},
            'duration': {'type': 'number'},
            'trimStart': {'type': 'number'},
            'volume': {'type': 'number'},
            'fadeIn': {'type': 'number'},
            'fadeOut': {'type': 'number'},
          },
        ),
        _tool(
          name: 'delete_audio_clip',
          description: 'Remove an audio clip from a track.',
          required: ['trackId', 'clipId'],
          properties: {
            'trackId': {'type': 'string'},
            'shotId': _shotIdProp,
            'clipId': {'type': 'string'},
          },
        ),
        _tool(
          name: 'apply_parallax_preset',
          description: 'AI macro: distribute layers across Z-depth and generate a smooth cinematic 2.5D camera parallax sweep (master or target shotId).',
          properties: {
            'shotId': _shotIdProp,
            'depthSpread': {'type': 'number', 'description': 'Total Z span (default 600).'},
            'cameraSweepX': {'type': 'number', 'description': 'Horizontal camera sweep amplitude (default 110).'},
            'cameraDollyZ': {'type': 'number', 'description': 'Camera Z dolly amplitude (default 65).'},
          },
        ),
        _tool(
          name: 'generate_smooth_orbit_path',
          description: 'AI macro: create a silky-smooth figure-8 or orbital Cubic Bézier motion path for a layer.',
          required: ['layerId'],
          properties: {
            'layerId': {'type': 'string'},
            'shotId': _shotIdProp,
            'radiusX': {'type': 'number'},
            'radiusY': {'type': 'number'},
            'depthWave': {'type': 'number'},
            'pattern': {'type': 'string', 'enum': ['orbit', 'figure8', 'arc']},
          },
        ),
        _tool(
          name: 'set_playhead',
          description: 'Seek the timeline playhead and optionally start/stop playback.',
          properties: {
            'time': {'type': 'number'},
            'playing': {'type': 'boolean'},
          },
        ),
        _tool(
          name: 'batch',
          description: 'Execute multiple Paradox commands atomically as a single undoable transaction.',
          required: ['commands'],
          properties: {
            'label': {'type': 'string'},
            'commands': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'type': {'type': 'string'},
                  'params': {'type': 'object'},
                },
              },
            },
          },
        ),
        _tool(
          name: 'undo',
          description: 'Undo the last state-changing command or AI batch.',
          properties: {},
        ),
        _tool(
          name: 'redo',
          description: 'Redo the last undone command.',
          properties: {},
        ),
      ];

  static Map<String, dynamic> _tool({
    required String name,
    required String description,
    Map<String, dynamic> properties = const {},
    List<String> required = const [],
  }) {
    return {
      'name': name,
      'description': description,
      'inputSchema': {
        'type': 'object',
        'properties': properties,
        if (required.isNotEmpty) 'required': required,
      },
    };
  }
}
