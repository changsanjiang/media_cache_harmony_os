import { IMCMediaContent, IMCMediaContentWriter } from "../defines/IMCMediaContent";
import { MCLogModule } from "../defines/MCLogModule";
import { MCAbortController } from "../utils/MCAbortController";
import MCDownload from "../utils/MCDownload";
import { MCDownloadRequest } from "../utils/MCDownloadRequest";
import { MCDownloadResponseHeaders } from "../utils/MCDownloadResponseHeaders";
import MCLogger from "../utils/MCLogger";
import { MCRange } from "../utils/MCRange";
import { BusinessError } from "@kit.BasicServicesKit";
import { generateResponseContentRange, parseResponseContentRange } from "../defines/IMCHttpResponseContentRange";
import { parseRequestRange } from "../defines/IMCHttpRequestRange";
import { MCMedia } from "./MCMedia";
import { MCMediaContentLoader } from "./MCMediaContentLoader";
import MCConfigs from "../utils/MCConfigs";

/**
 * 从远端拉取内容（支持 Range）并写入 cache。
 * 整包且 probe 后总长未知时须在下载结束后 commitContent；abort 未 commit 时 discardContent。
 */
export class MCMediaRemoteContentLoader extends MCMediaContentLoader {
  private mMedia: MCMedia;
  private mRequest: MCDownloadRequest;
  private mDownloadAbortController?: MCAbortController = undefined;
  private mContent?: IMCMediaContent = undefined;
  private mWriter?: IMCMediaContentWriter = undefined;
  /** 整包下载且 media.totalLength 为 MAX：结束前须 commit，否则 onClear 丢弃文件。 */
  private mCommitRequired = false;
  /** commitContent 成功后为 true，避免 abort 误删已提交内容。 */
  private mCommitted = false;
  private mSerialPromise = Promise.resolve();
  private mLastHeaders: MCDownloadResponseHeaders | undefined = undefined;

  constructor(clientId: number, loaderId: number, media: MCMedia, request: MCDownloadRequest) {
    super(clientId, loaderId);
    this.mMedia = media;
    this.mRequest = request;
  }

  async prepare(): Promise<void> {
    MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Preparing loader for URL: ${this.mRequest.url}`);

    const downloadRequest = new MCDownloadRequest(this.mRequest.url, this.mRequest.headers);
    if ( MCConfigs.requestHandler ) {
      MCConfigs.requestHandler(downloadRequest);
    }
    MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Download request created for URL: ${this.mRequest.url} with range: ${this.mRequest.rangeHeader}`);

    this.mDownloadAbortController = new MCAbortController();
    MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Starting download for URL: ${this.mRequest.url}`);
    MCDownload.download(downloadRequest, {
      headersReceive: (headers) => this.onHeadersReceive(headers),
      dataReceive: (data) => this.onDataReceive(data),
      dataEnd: () => this.onDataEnd(),
      signal: this.mDownloadAbortController.signal,
    }).then((res) => {
      MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Download completed for URL: ${this.mRequest.url}, Response headers: ${JSON.stringify(res.headers)}`);
      this.onComplete(res);
    }).catch((error: Error) => {
      MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Error during download for URL: ${this.mRequest.url} - ${(error as Error).message ?? ((error as BusinessError).code)}`);
      if ( this.mDownloadAbortController ) this.mDownloadAbortController = undefined;
      this.onError(error);
    });
  }

  private onHeadersReceive(headers: MCDownloadResponseHeaders): void { // 接收到headers的响应
    this.mLastHeaders = headers;
  }

  private onDataReceive(data: ArrayBuffer): void { // 接收到下载的数据
    // 由于重定向时可能会多次回调 onHeadersReceive,
    // 因此对 Headers 的处理移动到第一次接受 data 时处理;
    const headers = this.mLastHeaders;
    if ( headers ) {
      this.mLastHeaders = undefined;
      this.enqueueTask(async () => {
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Headers received for URL: ${this.mRequest.url}: ${JSON.stringify(headers)}`);

        if ( this.isAborted ) {
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Loader aborted, ignoring headers for URL: ${this.mRequest.url}`);
          return;
        }

        try {
          const contentRange = this.parseRemoteDownloadRange(headers);
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Content range parsed for URL: ${this.mRequest.url}. Range: ${JSON.stringify(contentRange)}, Headers: ${JSON.stringify(headers)}}`);

          this.mContent = await this.mMedia.createContentAt(contentRange.location);
          if ( this.isAborted ) {
            throw new Error(`Loader aborted after content creation`);
          }

          this.mCommitRequired =
            !this.mRequest.rangeHeader && this.mMedia.totalLength === Number.MAX_SAFE_INTEGER;
          this.mCommitted = false;

          this.mWriter = this.mContent.createWriter();
          MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Content created for URL: ${this.mRequest.url} with range: ${JSON.stringify(contentRange)}, commitRequired: ${this.mCommitRequired}`);

          MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Content ready. Invoking onPrepared`);
          this.onPrepared(this.mContent, contentRange);
        }
        catch (error) {
          MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Error processing headers for URL: ${this.mRequest.url} - ${(error as Error).message}. Stack trace: ${error.stack}`);
          this.onError(error);
        }
      });
    }

    this.enqueueTask(async () => {
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Data received for URL: ${this.mRequest.url}. Bytes: ${data.byteLength}`);

      if ( this.isAborted ) {
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Loader for URL: ${this.mRequest.url} is aborted. Ignoring data`);
        return;
      }

      if ( !this.mContent || !this.mWriter ) {
        MCLogger.warn(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Content or writer is undefined for URL: ${this.mRequest.url}`);
        return;
      }

      try {
        const offset = this.mContent.contentOffset + this.mContent.length;
        if ( MCConfigs.dataEncryptionHandler ) {
          const byteLength = data.byteLength;
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Encrypting data for URL: ${this.mRequest.url}. Offset: ${offset}, Bytes: ${byteLength}`);
          const result = await MCConfigs.dataEncryptionHandler(this.mRequest, offset, data);
          if ( result instanceof ArrayBuffer ) {
            // 比较数据长度
            // 加密后的数据长度必须与原始数据长度一致
            if ( result.byteLength != byteLength ) {
              MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] Encrypted data length mismatch. Offset: ${offset}, OriginalBytes: ${byteLength}, DecryptedBytes: ${result.byteLength}`);
              throw new Error(`Encrypted data length mismatch at offset ${offset}`);
            }
            data = result;
          }
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Data encryption completed for URL: ${this.mRequest.url}. Offset: ${offset}, Bytes: ${byteLength}`);
        }

        if ( this.isAborted ) {
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Loader aborted after encrypting data for URL: ${this.mRequest.url}`);
          return;
        }

        await this.mWriter.writeData(data, data.byteLength);
        MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Written ${data.byteLength} bytes to content for URL: ${this.mRequest.url}. Offset: ${offset}`);
      }
      catch (error) {
        MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Error writing data for URL: ${this.mRequest.url} - ${(error as Error).message}. Stack trace: ${error.stack}`);
        this.onError(error);
      }
    });
  }

  private onDataEnd(): void {
    this.mDownloadAbortController = undefined;
  }

  private async onComplete(res: MCDownload.Response): Promise<void> { // 下载完成后调用
    this.enqueueTask(async () => {
      if ( this.isAborted ) {
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Download aborted for URL: ${this.mRequest.url}. Completion process skipped`);
        return;
      }

      if ( !this.mContent || !this.mCommitRequired ) {
        return;
      }

      try {
        if ( res.statusCode !== 200 ) {
          throw new Error(`Expected 200 status code, but got ${res.statusCode}`);
        }

        await this.mMedia.commitContent(this.mContent);
        this.mCommitted = true;
        MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Content committed for URL: ${this.mRequest.url}`);

        if ( this.isAborted ) {
          throw new Error(`Loader aborted after committing content`);
        }
      }
      catch (error) {
        MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Error during onComplete for URL: ${this.mRequest.url} - ${error.message}. Stack trace: ${error.stack}`);
        this.onError(error);
      }
    });
  }

  protected async onClear(): Promise<void> { // 父类清理资源时调用
    MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Starting onClear for request: ${this.mRequest.url}. AbortController: ${this.mDownloadAbortController}, Content: ${this.mContent}, ContentWriter: ${this.mWriter}`);

    if ( this.mDownloadAbortController ) {
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Aborting download`);
      this.mDownloadAbortController.abort();
      this.mDownloadAbortController = undefined;
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Download aborted`);
    }

    const content = this.mContent;
    const writer = this.mWriter;

    if ( content ) {
      this.mContent = undefined;
      this.mWriter = undefined;

      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Closing content writer`);
      try {
        await writer?.close();
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Content writer closed successfully`);
      }
      catch (error) {
        MCLogger.warn(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Error closing writer for request: ${this.mRequest.url} - ${(error as Error).message}. Stack trace: ${error.stack}`);
      }

      if ( this.mCommitRequired && !this.mCommitted ) {
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Discarding uncommitted content`);
        try {
          await this.mMedia.discardContent(content);
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Uncommitted content discarded successfully`);
        }
        catch (error) {
          MCLogger.warn(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Remote] Error discarding content for request: ${this.mRequest.url} - ${(error as Error).message}. Stack trace: ${error.stack}`);
        }
      }
    }
  }

  /**
   * 首包响应 → 缓存读写范围。
   * 206：校验 Content-Range 与请求一致；200 整包：使用 IMCMedia.totalLength（未知时为 MAX）。
   */
  private parseRemoteDownloadRange(responseHeaders: MCDownloadResponseHeaders): MCRange {
    const request = this.mRequest;
    const media = this.mMedia;
    const requestRangeHeader = request.rangeHeader;
    const requestRange = requestRangeHeader ? parseRequestRange(requestRangeHeader) : undefined;
    if ( requestRange ) {
      if ( !media.byteRangeAccessSupported ) {
        throw new Error(`Byte range access is not supported for the requested content. Request range: ${JSON.stringify(requestRange)}`);
      }

      const contentType = responseHeaders['content-type'];
      if ( contentType && contentType != media.contentType ) {
        throw new Error(`Invalid server response: Mismatched content type. Expected: ${media.contentType}, Actual: ${contentType}, Request: ${JSON.stringify(request)}`);
      }

      const contentRangeHeader = responseHeaders['content-range'];
      if ( contentRangeHeader === undefined ) {
        throw new Error(`Response headers missing 'content-range' for the given request. Request: ${JSON.stringify(request)}, Response Headers: ${JSON.stringify(responseHeaders)}`);
      }

      const contentRange = parseResponseContentRange(contentRangeHeader);
      const requestContentRange = generateResponseContentRange(requestRange, media.totalLength);

      if ( requestContentRange.rangeStart !== contentRange.rangeStart ||
           requestContentRange.rangeEnd !== contentRange.rangeEnd ||
           requestContentRange.size !== contentRange.size ) {
        throw new Error(`Invalid server response: Mismatched content range. Expected: ${JSON.stringify(requestContentRange)}, Actual: ${JSON.stringify(contentRange)}, Request: ${JSON.stringify(request)}`);
      }
      return new MCRange(contentRange.rangeStart, contentRange.rangeEnd + 1 - contentRange.rangeStart);
    }
    return new MCRange(0, media.totalLength);
  }

  // 确保操作按顺序串行执行
  private enqueueTask(task: () => Promise<void>): void {
    this.mSerialPromise = this.mSerialPromise
      .then(() => task()) // 执行新任务
      .catch((e: Error) => this.onError(e)) // 捕获异常
  }
}