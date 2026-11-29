import { IMCMediaContent, IMCMediaContentWriter } from "../defines/IMCMediaContent";
import { MCLogModule } from "../defines/MCLogModule";
import { MCAbortController } from "../utils/MCAbortController";
import MCDownload from "../utils/MCDownload";
import { MCDownloadRequest } from "../utils/MCDownloadRequest";
import MCLogger from "../utils/MCLogger";
import { MCRange } from "../utils/MCRange";
import { BusinessError } from "@kit.BasicServicesKit";
import { MCMedia } from "./MCMedia";
import { MCMediaContentLoader } from "./MCMediaContentLoader";
import MCConfigs from "../utils/MCConfigs";

/** 整包 200 下载后经 applyContentTransform 改写再落盘；commit 前 abort 会 discardContent。 */
export class MCMediaTransformContentLoader extends MCMediaContentLoader {
  private mMedia: MCMedia;
  private mRequest: MCDownloadRequest;
  private mDownloadAbortController?: MCAbortController = undefined;
  private mContent?: IMCMediaContent = undefined;
  private mWriter?: IMCMediaContentWriter = undefined;
  private mCommitRequired = false;
  private mCommitted = false;

  constructor(clientId: number, loaderId: number, media: MCMedia, request: MCDownloadRequest) {
    super(clientId, loaderId);
    this.mMedia = media;
    this.mRequest = request;
  }

  async prepare(): Promise<void> {
    if ( this.mRequest.rangeHeader ) {
      this.onError(new Error(`[clientId: ${this.clientId}_${this.loaderId}] [Transform] Range requests are not supported. URL: ${this.mRequest.url}`)); // 目前仅处理200请求, request 的 Headers 中不能包含 Range;
      return;
    }

    MCLogger.info(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Preparing loader for URL: ${this.mRequest.url}`);

    const downloadRequest = new MCDownloadRequest(this.mRequest.url, this.mRequest.headers);
    if ( MCConfigs.requestHandler ) {
      MCConfigs.requestHandler(downloadRequest);
    }
    MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Download request created for URL: ${this.mRequest.url}`);

    this.mDownloadAbortController = new MCAbortController();
    MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Starting download for URL: ${this.mRequest.url}`);
    MCDownload.download(downloadRequest, {
      signal: this.mDownloadAbortController.signal,
    }).then((res) => {
      this.mDownloadAbortController = undefined;
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Download completed for URL: ${this.mRequest.url}, Response: ${JSON.stringify(res.headers)}`);
      this.onComplete(res);
    }).catch((error: Error) => {
      this.mDownloadAbortController = undefined;
      MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Error during download for URL: ${this.mRequest.url} - ${(error as Error).message ?? ((error as BusinessError).code)}`);
      if ( this.mDownloadAbortController ) this.mDownloadAbortController = undefined;
      this.onError(error);
    });
  }

  private async onComplete(res: MCDownload.Response): Promise<void> { // 下载完成后调用
    if ( this.isAborted ) {
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Download aborted for URL: ${this.mRequest.url}. Completion process skipped`);
      return;
    }

    try {
      if ( res.statusCode !== 200 ) {
        throw new Error(`Expected 200 status code, but got ${res.statusCode}`)
      }

      this.mContent = await this.mMedia.createContentAt(0);
      this.mCommitRequired = true;
      this.mCommitted = false;
      if ( this.isAborted ) {
        throw new Error(`Loader aborted after content creation`);
      }

      const data = res.body ? await this.mMedia.applyContentTransform(res.requestUrl, res.currentUrl, res.body) : undefined;
      if ( this.isAborted ) {
        throw new Error(`Loader aborted after content transform`);
      }

      // write buffer to content;
      this.mWriter = this.mContent.createWriter();
      if ( data ) await this.mWriter.writeData(data, data.byteLength);
      if ( this.isAborted ) {
        throw new Error(`Loader aborted after writing data`);
      }

      await this.mMedia.commitContent(this.mContent);
      this.mCommitted = true;
      if ( this.isAborted ) {
        throw new Error(`Loader aborted after committing content`);
      }
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Content committed for URL: ${this.mRequest.url}`);

      // content ready to read
      const range = new MCRange(this.mContent.contentOffset, this.mContent.length);
      this.onPrepared(this.mContent, range);
    }
    catch (error) {
      MCLogger.error(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Error during onComplete for URL: ${this.mRequest.url} - ${error.message}. Stack trace: ${error.stack}`);
      this.onError(error)
      throw error as Error;
    }
  }

  protected async onClear(): Promise<void> { // 父类在清理资源时调用;
    MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Starting onClear for request: ${this.mRequest.url}. AbortController: ${this.mDownloadAbortController}, Content: ${this.mContent}, ContentWriter: ${this.mWriter}`);

    if ( this.mDownloadAbortController ) {
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Aborting download`);
      this.mDownloadAbortController.abort();
      this.mDownloadAbortController = undefined;
      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Download aborted`);
    }

    const content = this.mContent;
    const writer = this.mWriter;

    if ( content ) {
      this.mContent = undefined;
      this.mWriter = undefined;

      MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Closing content writer`);
      try {
        await writer?.close();
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Content writer closed successfully`);
      }
      catch (error) {
        MCLogger.warn(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Error closing writer for request: ${this.mRequest.url} - ${(error as Error).message}. Stack trace: ${error.stack}`);
      }

      if ( this.mCommitRequired && !this.mCommitted ) {
        MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Discarding uncommitted content`);
        try {
          await this.mMedia.discardContent(content);
          MCLogger.debug(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Uncommitted content discarded successfully`);
        }
        catch (error) {
          MCLogger.warn(MCLogModule.MCMediaContentLoader, () => `[clientId: ${this.clientId}_${this.loaderId}] [Transform] Error discarding content for request: ${this.mRequest.url} - ${(error as Error).message}. Stack trace: ${error.stack}`);
        }
      }
    }
  }
}