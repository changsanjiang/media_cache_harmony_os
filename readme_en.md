# MediaCache for HarmonyOS

Play-while-cache for audio and video (MP3, MP4, HLS/m3u8, MPEG-DASH, and more). The library proxies media requests and serves cached bytes when available, reducing bandwidth and improving playback smoothness.

---

#### Key features

- **Play-while-cache** for three kinds of remote sources:
  - **File-based media** — common formats such as MP3, AAC, WAV, FLAC, OGG, MP4, MOV, etc.
  - **HTTP Live Streaming (HLS / m3u8)** — parses playlists and proxies segment requests.
  - **MPEG-DASH (MPD)** — parses manifests and proxies segments (video, audio, subtitles). Playback with caching is supported; prefetch and export capabilities vary by asset type (see package docs).
- **Prefetch** — cache a byte budget or full content ahead of playback; HLS supports segment-count prefetch.
- **Encrypt on write, decrypt on read** — hooks when persisting and when serving data to the player.
- **Export** — copy cached (and if needed, remaining) media into a directory for offline use.
- **Virtual resources** — expose local files, in-memory buffers, or other sources as HTTP URLs the player can open.

---

#### Install

```shell
ohpm i @sj/mediacache
```

---

#### Add to your module

In the module’s `oh-package.json5`, add the dependency and sync:

```json
{
  "dependencies": {
    "@sj/mediacache": "^1.2.2"
  }
}
```

---

#### Initialization

Start the local proxy before generating proxy URLs:

```ts
await MCMediaCache.prepare(getContext());
```

---

#### Playback

Build a proxy URL from the original URL, then pass it to your player (e.g. `AVPlayer`):

```ts
const resUrl = 'http://www.example.com/video.mp4';
const proxyUrl = await MCMediaCache.proxy(resUrl);

const player: media.AVPlayer;
player.url = proxyUrl;
```

---

#### Prefetch

- **Prefetch by size** (typical for progressive files):

  ```ts
  MCMediaCache.prefetch(resUrl, {
    prefetchSize: 5 * 1024 * 1024,
    onProgress: (progress) => console.log(`[progress] ${progress}`)
  });
  ```

- **Prefetch by segment count** (mainly for HLS playlists with multiple `.ts` segments):

  ```ts
  MCMediaCache.prefetch(resUrl, {
    prefetchSegmentCount: 1,
    onProgress: (progress) => console.log(`[progress] ${progress}`)
  });
  ```

---

#### Export

- **Export to disk** — if only part of the media is cached, the library fetches the rest; if the cache is complete, no extra network I/O is needed:

  ```ts
  const ctx = this.getUIContext().getHostContext()!;
  const targetDir = ctx.filesDir + '/my_exports/video1';
  const resUrl = 'http://www.example.com/video.mp4';

  MCMediaCache.exportToDirectory(resUrl, targetDir, {
    conflictStrategy: MCCopyFileConflictStrategy.Overwrite,
    onProgress: (progress) => {
      console.log(`[export progress] ${progress}`);
    }
  }).then(() => {
    console.log('Export succeeded');
  }).catch((e: Error) => {
    console.log(`Export failed: ${e.message}`);
  });
  ```

- **Play exported content** — proxy an export directory and use the returned URL:

  ```ts
  const ctx = this.getUIContext().getHostContext()!;
  const targetDir = ctx.filesDir + '/my_exports/video1';

  const proxyUrl = await MCMediaCache.proxyDir(targetDir);

  const player: media.AVPlayer;
  player.url = proxyUrl;
  ```

---

#### Virtual resource proxy

Map a local file, buffer, or other source to an HTTP URL:

```ts
const filePath = '...';

MCMediaCache.setVirtualResource('key-local-media', { filePath: filePath });

const proxyUrl = await MCMediaCache.proxyVirtualResource('key-local-media');
player.url = proxyUrl;
```

Use a globally unique key when calling `setVirtualResource`.

---

#### Other configuration

- **Request headers** — mutate outbound requests (headers, cookies, etc.) before download:

  ```ts
  MCMediaCache.setRequestHandler((request) => {
    request.setHeader('key', 'value');
  });
  ```

- **Encryption on cache write**:

  ```ts
  MCMediaCache.setDataEncryptionHandler(async (resUrl, dataOffset, data) => {
    // return transformed ArrayBuffer if needed
  });
  ```

- **Decryption when serving to the player**:

  ```ts
  MCMediaCache.setDataDecryptionHandler(async (resUrl, dataOffset, data) => {
    // return decrypted ArrayBuffer if needed
  });
  ```

- **Asset identity** — normalize URLs so the same logical asset shares one cache (e.g. strip volatile query params):

  ```ts
  MCMediaCache.setAssetIdentifierPreprocessor(async (url) => {
    const index = url.indexOf('?');
    return index !== -1 ? url.slice(0, index) : url;
  });
  ```

- **Cache policy** (`0` = no limit for numeric limits below):
  - **Entry count** — evict oldest when exceeded:
    ```ts
    MCMediaCache.cacheConfig.countLimit = 0;
    ```
  - **Max age** (milliseconds):
    ```ts
    MCMediaCache.cacheConfig.maxAge = 0;
    ```
  - **Total cache disk usage** (bytes):
    ```ts
    MCMediaCache.cacheConfig.maxDiskSize = 0;
    ```
  - **Free-disk warning threshold** (bytes) — evict when free space drops below:
    ```ts
    MCMediaCache.cacheConfig.diskSpaceWarningThreshold = 0;
    ```

- **Logging**:

  ```ts
  MCMediaCache.setLogEnabled(BuildProfile.DEBUG);
  MCMediaCache.setLogLevel(MCLogLevel.DEBUG);
  MCMediaCache.setLogWhiteModules([
    MCLogModule.MCHttpConnectionSession,
    MCLogModule.MCHttpResponseAdapter
  ]);
  ```

---

#### Developer documentation

- [Architecture: layout and module relationships](docs/ARCHITECTURE.md) (Chinese; code and paths are language-agnostic)
- OpenSpec: `openspec/specs/mediacache-{domain,http-session,cache-policy,http-transport,http-server-srp,content-transform-probe}/`; archives under `openspec/changes/archive/2026-11-{20,28}-mediacache-*/`
- Module refinement skill: `.cursor/skills/mediacache-module-refine/SKILL.md`

---

#### Repositories

- GitHub: [https://github.com/changsanjiang/media_cache_harmony_os](https://github.com/changsanjiang/media_cache_harmony_os)
- Gitee: [https://gitee.com/changsanjiang/media_cache_harmony_os](https://gitee.com/changsanjiang/media_cache_harmony_os)

---

#### Feedback

QQ group: 1053841673