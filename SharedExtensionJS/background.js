// Pipeline — Background Script
// Routes messages between content script and native layer (Safari native handler
// or Chrome native messaging host).

console.log("[Pipeline SW] background.js loaded at", new Date().toISOString());

const isSafari = typeof browser !== "undefined" && typeof browser.runtime.sendNativeMessage === "function";
const NATIVE_MESSAGE_TIMEOUT_MS = 60000;
const NATIVE_TIMEOUT_ERROR = "Native host timed out. Check Pipeline app permissions and host install.";
const MAX_ATTACHMENT_BYTES = 8 * 1024 * 1024;
const MAX_TOTAL_ATTACHMENT_BYTES = 20 * 1024 * 1024;

// ---------------------------------------------------------------------------
// Tab extraction cache
// ---------------------------------------------------------------------------

const runtime = typeof browser !== "undefined" ? browser : chrome;
const tabCache = new Map();

runtime.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.url || changeInfo.status === "loading") {
    tabCache.delete(tabId);
  }
});

runtime.tabs.onRemoved.addListener((tabId) => {
  tabCache.delete(tabId);
});

// ---------------------------------------------------------------------------
// Message handling
// ---------------------------------------------------------------------------

function withTimeout(promise, timeoutMs, message) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      reject(new Error(message));
    }, timeoutMs);

    promise
      .then((value) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        resolve(value);
      })
      .catch((err) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        reject(err instanceof Error ? err : new Error(String(err)));
      });
  });
}

runtime.runtime.onMessage.addListener((request, sender, sendResponse) => {
  console.log("[Pipeline SW] onMessage:", request?.action, "from", sender?.tab?.url || "popup");

  if (request.action === "saveJobToPipeline") {
    handleSave(request.data, Boolean(request.saveForLater))
      .then((result) => {
        console.log("[Pipeline SW] handleSave →", result);
        sendResponse(result);
      })
      .catch((err) => {
        console.error("[Pipeline SW] handleSave threw:", err);
        sendResponse({ success: false, error: err.message });
      });
    return true; // async
  }

  if (request.action === "reviewJobWithAI") {
    handleReview(request.data)
      .then((result) => {
        console.log("[Pipeline SW] handleReview →", result);
        sendResponse(result);
      })
      .catch((err) => {
        console.error("[Pipeline SW] handleReview threw:", err);
        sendResponse({ success: false, error: err.message });
      });
    return true;
  }

  if (request.action === "importJobAlert") {
    handleAlertImport(request.data)
      .then((result) => sendResponse(result))
      .catch((err) => sendResponse({ success: false, error: err.message }));
    return true;
  }

  if (request.action === "diagnoseNativeHost") {
    handleDiagnose()
      .then((result) => sendResponse(result))
      .catch((err) => sendResponse({ success: false, error: err.message }));
    return true;
  }

  if (request.action === "checkDuplicate") {
    handleDuplicateCheck(request.data)
      .then((result) => sendResponse(result))
      .catch((err) => sendResponse({ success: false, error: err.message }));
    return true;
  }

  if (request.action === "getCachedExtraction") {
    const tabId = sender.tab?.id || request.tabId;
    const cached = tabId ? tabCache.get(tabId) : null;
    sendResponse(cached || { success: false });
    return;
  }

  if (request.action === "cacheExtraction") {
    const tabId = sender.tab?.id || request.tabId;
    if (tabId && request.data) {
      tabCache.set(tabId, { success: true, data: request.data, cachedAt: Date.now() });
    }
    sendResponse({ success: true });
    return;
  }
});

// ---------------------------------------------------------------------------
// Native communication
// ---------------------------------------------------------------------------

async function sendNativeMessage(command, payload) {
  const message = { command, ...payload };
  console.log("[Pipeline SW] sendNativeMessage", command, "payload keys:", Object.keys(payload), "isSafari:", isSafari);

  if (isSafari) {
    // Safari Web Extension — sends to SafariWebExtensionHandler
    return withTimeout(
      browser.runtime.sendNativeMessage("application.id", message),
      NATIVE_MESSAGE_TIMEOUT_MS,
      NATIVE_TIMEOUT_ERROR
    );
  }

  // Chrome — sends to native messaging host
  return withTimeout(
    new Promise((resolve, reject) => {
      chrome.runtime.sendNativeMessage(
        "io.github.digitaltracer.pipeline",
        message,
        (response) => {
          if (chrome.runtime.lastError) {
            const original = chrome.runtime.lastError.message || "";
            const stale = /native messaging host( | not | not found| was not found)|specified native messaging host/i.test(original);
            const friendly = stale
              ? "Pipeline native host is not installed or its binary path is stale. Open Pipeline in Xcode and rebuild (Cmd+R) to re-register the host."
              : original;
            reject(new Error(friendly));
          } else {
            resolve(response);
          }
        }
      );
    }),
    NATIVE_MESSAGE_TIMEOUT_MS,
    NATIVE_TIMEOUT_ERROR
  );
}

// ---------------------------------------------------------------------------
// Command handlers
// ---------------------------------------------------------------------------

async function handleSave(jobData, saveForLater = false) {
  try {
    const response = await sendNativeMessage("parse", {
      url: jobData.url,
      title: jobData.title,
      company: jobData.company,
      location: jobData.location,
      description: jobData.description,
      contact: jobData.contact || null,
      platform: jobData.platform,
      postedAt: jobData.postedAt,
      applicationDeadline: jobData.applicationDeadline,
      saveForLater,
    });
    return response;
  } catch (err) {
    return { success: false, error: err.message };
  }
}

async function handleReview(jobData) {
  try {
    const attachments = await fetchSelectedAttachments(jobData.attachments || []);
    const response = await sendNativeMessage("review", {
      url: jobData.url,
      title: jobData.title,
      company: jobData.company,
      location: jobData.location,
      description: jobData.description,
      rawText: jobData.rawText || jobData.description,
      platform: jobData.platform,
      postedAt: jobData.postedAt,
      applicationDeadline: jobData.applicationDeadline,
      attachments,
    });
    return response;
  } catch (err) {
    return { success: false, error: err.message };
  }
}

async function handleAlertImport(jobAlert) {
  try {
    const jobs = (jobAlert?.jobs || []).map((job) => ({
      source: job.source,
      postingID: job.postingID,
      url: job.url,
      title: job.title,
      company: job.company,
      location: job.location,
    }));
    return await sendNativeMessage("alert-import", { jobs });
  } catch (err) {
    return { success: false, error: err.message };
  }
}

async function handleDiagnose() {
  try {
    const callerOrigin = runtime.runtime?.id ? `chrome-extension://${runtime.runtime.id}/` : "";
    return await sendNativeMessage("diagnose", { callerOrigin });
  } catch (err) {
    return {
      success: false,
      error: err.message,
      hint: "Check that the Chrome native messaging host is installed, the extension ID matches onkppiodpcchcgjcfkpdbaiadjdcaejf, and Chrome was restarted after install.",
    };
  }
}

async function fetchSelectedAttachments(attachments) {
  const selected = attachments.filter((attachment) => attachment?.selected && attachment.url);
  const payload = [];
  let totalBytes = 0;

  for (const attachment of selected) {
    const response = await fetch(attachment.url, { credentials: "include" });
    if (!response.ok) {
      payload.push({
        id: attachment.id,
        filename: attachment.filename || "attachment",
        mimeType: attachment.mimeType || "",
        error: `Download failed: HTTP ${response.status}`,
      });
      continue;
    }

    const blob = await response.blob();
    if (blob.size > MAX_ATTACHMENT_BYTES || totalBytes + blob.size > MAX_TOTAL_ATTACHMENT_BYTES) {
      payload.push({
        id: attachment.id,
        filename: attachment.filename || "attachment",
        mimeType: blob.type || attachment.mimeType || "",
        size: blob.size,
        error: "Attachment skipped because it is too large for browser handoff.",
      });
      continue;
    }

    const base64Data = await blobToBase64(blob);
    totalBytes += blob.size;
    payload.push({
      id: attachment.id,
      filename: attachment.filename || "attachment",
      mimeType: blob.type || attachment.mimeType || "",
      size: blob.size,
      base64Data,
    });
  }

  return payload.filter((attachment) => attachment.base64Data);
}

async function blobToBase64(blob) {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = "";
  const chunkSize = 0x8000;
  for (let index = 0; index < bytes.length; index += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(index, index + chunkSize));
  }
  return btoa(binary);
}

async function handleDuplicateCheck(jobData) {
  try {
    const response = await sendNativeMessage("check-duplicate", {
      url: jobData.url,
      company: jobData.company,
      role: jobData.title,
    });
    return response;
  } catch (err) {
    return { success: false, error: err.message };
  }
}
