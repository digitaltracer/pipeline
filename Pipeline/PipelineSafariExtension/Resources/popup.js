// Pipeline — Popup Script
// Orchestrates data extraction and saving to the native app.

(() => {
  "use strict";

  const runtime = typeof browser !== "undefined" ? browser : chrome;

  // DOM references
  const statusEl = document.getElementById("status");
  const statusIcon = document.getElementById("status-icon");
  const statusText = document.getElementById("status-text");
  const loadingEl = document.getElementById("loading");
  const previewEl = document.getElementById("preview");
  const emptyEl = document.getElementById("empty");
  const saveBtn = document.getElementById("save-btn");
  const reviewAIBtn = document.getElementById("review-ai-btn");
  const saveForLaterBtn = document.getElementById("save-for-later-btn");
  const copyJsonBtn = document.getElementById("copy-json-btn");
  const diagnoseBtn = document.getElementById("diagnose-btn");
  const debugBtn = document.getElementById("debug-btn");
  const domDebugBtn = document.getElementById("dom-debug-btn");
  const reExtractBtn = document.getElementById("re-extract-btn");

  const previewTitle = document.getElementById("preview-title");
  const previewCompany = document.getElementById("preview-company");
  const previewLocation = document.getElementById("preview-location");
  const salaryField = document.getElementById("salary-field");
  const previewSalary = document.getElementById("preview-salary");
  const previewDescription = document.getElementById("preview-description");
  const attachmentsField = document.getElementById("attachments-field");
  const attachmentsList = document.getElementById("attachments-list");
  const emptyReason = document.getElementById("empty-reason");
  const diagnosticsEl = document.getElementById("diagnostics");
  const diagnosticsContent = document.getElementById("diagnostics-content");
  const jobAlertEl = document.getElementById("job-alert");
  const jobAlertText = document.getElementById("job-alert-text");
  const jobAlertBtn = document.getElementById("job-alert-btn");

  let extractedData = null;
  let descriptionPreviewText = ""; // track the formatted preview for edit detection

  // ---------------------------------------------------------------------------
  // UI helpers
  // ---------------------------------------------------------------------------

  function showOnly(el) {
    [loadingEl, previewEl, emptyEl].forEach((e) => e.classList.add("hidden"));
    el.classList.remove("hidden");
  }

  function showStatus(type, message) {
    statusEl.className = `status ${type}`;
    statusIcon.textContent = type === "success" ? "\u2713" : type === "warning" ? "\u26A0" : "\u2717";
    statusText.textContent = message;
    statusEl.classList.remove("hidden");
  }

  function hideStatus() {
    statusEl.classList.add("hidden");
  }

  function setEmptyReason(message) {
    if (!message) {
      emptyReason.classList.add("hidden");
      emptyReason.textContent = "";
      return;
    }
    emptyReason.textContent = message;
    emptyReason.classList.remove("hidden");
  }

  function resetSaveButtons() {
    saveBtn.disabled = false;
    saveBtn.innerHTML = '<span class="btn-icon">+</span> Save to Pipeline';
    reviewAIBtn.disabled = false;
    reviewAIBtn.textContent = "Review with AI in Pipeline";
    saveForLaterBtn.disabled = false;
    saveForLaterBtn.textContent = "Save for Later";
  }

  function resetCopyJsonButton() {
    copyJsonBtn.disabled = false;
    copyJsonBtn.textContent = "Copy Parsed JSON";
  }

  function formatDescriptionPreview(text, maxLength = 2000) {
    const normalized = String(text || "").replace(/\r\n?/g, "\n").trim();
    if (!normalized) return "";
    if (normalized.length <= maxLength) return normalized;
    return `${normalized.substring(0, maxLength).trimEnd()}...`;
  }

  function setSavingState(mode) {
    saveBtn.disabled = true;
    reviewAIBtn.disabled = true;
    saveForLaterBtn.disabled = true;
    saveBtn.textContent = mode === "save" ? "Saving..." : "Save to Pipeline";
    reviewAIBtn.textContent = mode === "review" ? "Opening Pipeline..." : "Review with AI in Pipeline";
    saveForLaterBtn.textContent = mode === "queue" ? "Queuing..." : "Save for Later";
  }

  function populatePreview(fromCache) {
    if (!extractedData) return;

    resetSaveButtons();
    resetCopyJsonButton();

    previewTitle.value = extractedData.title || "";
    previewCompany.value = extractedData.company || "";
    previewLocation.value = extractedData.location || "";
    if (extractedData.salary) {
      previewSalary.value = extractedData.salary;
      salaryField.classList.remove("hidden");
    } else {
      salaryField.classList.add("hidden");
    }
    descriptionPreviewText = formatDescriptionPreview(extractedData.description);
    previewDescription.value = descriptionPreviewText;
    renderAttachments(extractedData.attachments || []);
    renderJobAlert(extractedData.jobAlert);

    if (fromCache) {
      reExtractBtn.classList.remove("hidden");
    } else {
      reExtractBtn.classList.add("hidden");
    }

    showOnly(previewEl);
  }

  function renderDiagnostics(diag) {
    if (!diag || !diagnosticsEl || !diagnosticsContent) return;

    let html = `<div class="field-status"><span>Platform</span><span>${diag.platform || "Unknown"}</span></div>`;
    if (diag.siteKey) {
      html += `<div class="field-status"><span>Site</span><span>${diag.siteKey}</span></div>`;
    }
    if (diag.resultState) {
      html += `<div class="field-status"><span>State</span><span>${diag.resultState}</span></div>`;
    }
    html += `<div class="field-status"><span>Confidence</span><span>${(diag.confidence * 100).toFixed(0)}%</span></div>`;

    if (diag.staleAdapter) {
      html += `<div class="field-status"><span>Adapter</span><span class="missing">Site changed</span></div>`;
    }

    if (diag.fieldsFound) {
      for (const [field, found] of Object.entries(diag.fieldsFound)) {
        const cls = found ? "found" : "missing";
        const icon = found ? "\u2713" : "\u2717";
        html += `<div class="field-status"><span>${field}</span><span class="${cls}">${icon}</span></div>`;
      }
    }

    if (typeof diag.descriptionLength === "number") {
      html += `<div class="field-status"><span>Desc. length</span><span>${diag.descriptionLength} chars</span></div>`;
    }

    if (Array.isArray(diag.validationErrors) && diag.validationErrors.length) {
      html += `<div class="field-status"><span>Validation</span><span>${diag.validationErrors.join(", ")}</span></div>`;
    }

    if (Array.isArray(diag.missingRequiredSelectors) && diag.missingRequiredSelectors.length) {
      html += `<div class="field-status"><span>Missing selectors</span><span>${diag.missingRequiredSelectors.join(", ")}</span></div>`;
    }

    if (diag.domFingerprint) {
      html += `<div class="field-status"><span>DOM fingerprint</span><span>${diag.domFingerprint}</span></div>`;
    }

    diagnosticsContent.innerHTML = html;
    diagnosticsEl.classList.remove("hidden");
  }

  function hideDiagnostics() {
    if (diagnosticsEl) diagnosticsEl.classList.add("hidden");
  }

  function getEditedData() {
    if (!extractedData) return extractedData;

    const edited = { ...extractedData };
    const titleVal = previewTitle.value.trim();
    const companyVal = previewCompany.value.trim();
    const locationVal = previewLocation.value.trim();
    const salaryVal = previewSalary.value.trim();
    const descVal = previewDescription.value.trim();

    if (titleVal) edited.title = titleVal;
    if (companyVal) edited.company = companyVal;
    edited.location = locationVal;
    edited.salary = salaryVal;

    // Only override description if user actually edited it
    if (descVal && descVal !== descriptionPreviewText) {
      edited.description = descVal;
    }

    edited.attachments = selectedAttachments();

    return edited;
  }

  function attachmentIconFor(mimeType) {
    const mime = String(mimeType || "").toLowerCase();
    if (mime.startsWith("image/")) return "\u{1F5BC}\u{FE0F}";
    if (mime === "application/pdf" || mime.includes("/pdf")) return "\u{1F4C4}";
    if (mime.startsWith("text/") || mime.includes("word") || mime.includes("document")) return "\u{1F4C4}";
    if (mime.includes("zip") || mime.includes("compressed") || mime.includes("archive")) return "\u{1F5C4}\u{FE0F}";
    if (mime.startsWith("audio/")) return "\u{1F3B5}";
    if (mime.startsWith("video/")) return "\u{1F3AC}";
    return "\u{1F4CE}";
  }

  function renderAttachments(attachments) {
    if (!attachmentsField || !attachmentsList) return;
    attachmentsList.innerHTML = "";

    if (!Array.isArray(attachments) || attachments.length === 0) {
      attachmentsField.classList.add("hidden");
      return;
    }

    attachments.forEach((attachment, index) => {
      const id = attachment.id || `attachment-${index}`;
      attachment.id = id;

      const row = document.createElement("label");
      row.className = "attachment-option";

      const checkbox = document.createElement("input");
      checkbox.type = "checkbox";
      checkbox.dataset.attachmentId = id;
      checkbox.checked = true;

      const icon = document.createElement("span");
      icon.className = "attachment-icon";
      icon.setAttribute("aria-hidden", "true");
      icon.textContent = attachmentIconFor(attachment.mimeType);

      const text = document.createElement("span");
      text.className = "attachment-text";

      const name = document.createElement("span");
      name.className = "attachment-name";
      name.textContent = attachment.filename || "Attachment";
      name.title = name.textContent;
      text.appendChild(name);

      const metaText = [attachment.mimeType, attachment.sizeText].filter(Boolean).join(" · ");
      if (metaText) {
        const meta = document.createElement("span");
        meta.className = "attachment-meta";
        meta.textContent = metaText;
        text.appendChild(meta);
      }

      row.appendChild(checkbox);
      row.appendChild(icon);
      row.appendChild(text);
      attachmentsList.appendChild(row);
    });

    attachmentsField.classList.remove("hidden");
  }

  function renderJobAlert(jobAlert) {
    if (!jobAlertEl) return;
    const count = Array.isArray(jobAlert?.jobs) ? jobAlert.jobs.length : 0;
    if (!count) {
      jobAlertEl.classList.add("hidden");
      return;
    }
    const label = jobAlert.sourceLabel ? `${jobAlert.sourceLabel} ` : "";
    jobAlertText.textContent = `${count} job${count === 1 ? "" : "s"} found in this ${label}alert`;
    jobAlertBtn.disabled = false;
    jobAlertBtn.textContent = "Send to Pipeline Discover";
    jobAlertEl.classList.remove("hidden");
  }

  async function sendJobAlert() {
    const jobAlert = extractedData?.jobAlert;
    if (!jobAlert?.jobs?.length) return;

    jobAlertBtn.disabled = true;
    jobAlertBtn.textContent = "Sending...";
    hideStatus();

    try {
      const result = await runtime.runtime.sendMessage({ action: "importJobAlert", data: jobAlert });
      if (result?.success) {
        const imported = result.imported ?? jobAlert.jobs.length;
        showStatus("success", `Sent ${imported} job${imported === 1 ? "" : "s"} to Discover. Open Pipeline to see them.`);
        jobAlertBtn.textContent = "Sent to Discover";
        return;
      }
      showStatus("error", result?.error || "Failed to send the alert to Pipeline.");
    } catch (err) {
      showStatus("error", `Error: ${err.message}`);
    }
    jobAlertBtn.disabled = false;
    jobAlertBtn.textContent = "Send to Pipeline Discover";
  }

  function selectedAttachments() {
    const attachments = Array.isArray(extractedData?.attachments) ? extractedData.attachments : [];
    if (!attachments.length || !attachmentsList) return [];
    const selectedIDs = new Set(
      [...attachmentsList.querySelectorAll("input[type='checkbox']:checked")]
        .map((input) => input.dataset.attachmentId)
    );
    return attachments.map((attachment) => ({
      ...attachment,
      selected: selectedIDs.has(attachment.id),
    }));
  }

  async function ensureContentScript(tabId) {
    try {
      await runtime.tabs.sendMessage(tabId, { action: "ping" });
      return;
    } catch {
      // Content script is likely not injected for this tab yet.
    }

    if (!runtime.scripting || typeof runtime.scripting.executeScript !== "function") return;

    try {
      await runtime.scripting.executeScript({
        target: { tabId },
        files: ["content.js"],
      });
      await new Promise((resolve) => setTimeout(resolve, 120));
    } catch (err) {
      console.warn("Pipeline: could not inject content script:", err);
    }
  }

  async function getActiveTabId() {
    const [tab] = await runtime.tabs.query({ active: true, currentWindow: true });
    if (!tab?.id) throw new Error("Could not determine active tab.");
    return tab.id;
  }

  async function copyText(value) {
    const text = String(value || "");
    if (!text) throw new Error("Nothing to copy.");

    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      return;
    }

    const textarea = document.createElement("textarea");
    textarea.value = text;
    textarea.setAttribute("readonly", "");
    textarea.style.position = "fixed";
    textarea.style.opacity = "0";
    document.body.appendChild(textarea);
    textarea.select();
    document.execCommand("copy");
    document.body.removeChild(textarea);
  }

  async function copyDebugPacket() {
    debugBtn.disabled = true;
    const prevLabel = debugBtn.textContent;
    debugBtn.textContent = "Collecting...";

    try {
      const tabId = await getActiveTabId();
      await ensureContentScript(tabId);
      const response = await runtime.tabs.sendMessage(tabId, { action: "collectDebugPacket" });

      if (!response?.success || !response.data) {
        throw new Error(response?.error || "Could not collect debug packet.");
      }

      await copyText(JSON.stringify(response.data, null, 2));
      showStatus("success", "Debug packet copied. Paste it in chat.");
    } catch (err) {
      showStatus("error", `Debug copy failed: ${err.message}`);
    } finally {
      debugBtn.disabled = false;
      debugBtn.textContent = prevLabel;
    }
  }

  async function copyDomDebugPacket() {
    domDebugBtn.disabled = true;
    const prevLabel = domDebugBtn.textContent;
    domDebugBtn.textContent = "Collecting...";

    try {
      const tabId = await getActiveTabId();
      await ensureContentScript(tabId);
      const response = await runtime.tabs.sendMessage(tabId, { action: "collectDomDebugPacket" });

      if (!response?.success || !response.data) {
        throw new Error(response?.error || "Could not collect DOM debug packet.");
      }

      await copyText(JSON.stringify(response.data, null, 2));
      showStatus("success", "DOM debug copied. Paste it in chat.");
    } catch (err) {
      showStatus("error", `DOM debug copy failed: ${err.message}`);
    } finally {
      domDebugBtn.disabled = false;
      domDebugBtn.textContent = prevLabel;
    }
  }

  async function copyParsedJson() {
    const data = getEditedData();
    if (!data) {
      showStatus("error", "No parsed data available to copy.");
      return;
    }

    copyJsonBtn.disabled = true;
    copyJsonBtn.textContent = "Copying...";

    try {
      await copyText(JSON.stringify(data, null, 2));
      showStatus("success", "Parsed JSON copied.");
      copyJsonBtn.textContent = "Copied";
      setTimeout(() => {
        if (!copyJsonBtn.disabled) {
          copyJsonBtn.textContent = "Copy Parsed JSON";
        }
      }, 1200);
    } catch (err) {
      showStatus("error", `Copy failed: ${err.message}`);
      copyJsonBtn.textContent = "Copy Parsed JSON";
    } finally {
      copyJsonBtn.disabled = false;
    }
  }

  async function diagnoseNativeHost() {
    if (!diagnoseBtn) return;
    diagnoseBtn.disabled = true;
    const prevLabel = diagnoseBtn.textContent;
    diagnoseBtn.textContent = "Checking...";

    try {
      const result = await runtime.runtime.sendMessage({ action: "diagnoseNativeHost" });
      if (result?.success) {
        const storeAccess = result.storeAccessError ? ` Store issue: ${result.storeAccessError}` : "";
        showStatus("success", `Native host connected.${storeAccess}`);
      } else {
        showStatus("error", result?.hint || result?.error || "Native host check failed.");
      }
    } catch (err) {
      showStatus("error", `Native host check failed: ${err.message}`);
    } finally {
      diagnoseBtn.disabled = false;
      diagnoseBtn.textContent = prevLabel;
    }
  }

  // ---------------------------------------------------------------------------
  // Extraction
  // ---------------------------------------------------------------------------

  async function extractFromPage(skipCache) {
    showOnly(loadingEl);
    hideStatus();
    setEmptyReason("");
    hideDiagnostics();
    salaryField.classList.add("hidden");

    try {
      const tabId = await getActiveTabId();

      // Check cache first (unless re-extracting)
      if (!skipCache) {
        try {
          const cached = await runtime.runtime.sendMessage({
            action: "getCachedExtraction",
            tabId,
          });
          if (cached?.success && cached.data) {
            extractedData = cached.data;
            populatePreview(true);
            return;
          }
        } catch {
          // Cache miss or unsupported — proceed with fresh extraction
        }
      }

      await ensureContentScript(tabId);

      const response = await runtime.tabs.sendMessage(tabId, { action: "extractJobData" });

      if (!response?.success || !response.data) {
        const message = response?.diagnostics?.staleAdapter
          ? "This supported site changed. Copy the debug packet and send it back so the adapter can be updated."
          : response?.error || "This page does not look like a complete job posting.";
        setEmptyReason(message);
        if (response?.diagnostics) {
          renderDiagnostics(response.diagnostics);
        }
        showOnly(emptyEl);
        return;
      }

      extractedData = response.data;

      // Cache the result
      try {
        await runtime.runtime.sendMessage({
          action: "cacheExtraction",
          tabId,
          data: response.data,
        });
      } catch {
        // Cache storage failed — not critical
      }

      populatePreview(false);
    } catch (err) {
      console.error("Pipeline extraction error:", err);
      setEmptyReason(err.message || "Could not extract job details from this page.");
      showOnly(emptyEl);
    }
  }

  // ---------------------------------------------------------------------------
  // Save
  // ---------------------------------------------------------------------------

  async function saveJob(saveForLater = false) {
    if (!extractedData) return;

    setSavingState(saveForLater ? "queue" : "save");
    hideStatus();

    try {
      await doSave(saveForLater);
    } catch (err) {
      showStatus("error", `Error: ${err.message}`);
      resetSaveButtons();
    }
  }

  async function reviewWithAI() {
    console.log("[Pipeline popup] reviewWithAI clicked, extractedData?", !!extractedData);
    if (!extractedData) return;

    setSavingState("review");
    hideStatus();

    try {
      const dataToReview = getEditedData();
      console.log("[Pipeline popup] sending reviewJobWithAI with", Array.isArray(dataToReview.attachments) ? dataToReview.attachments.length : 0, "attachment entries");
      const result = await runtime.runtime.sendMessage({
        action: "reviewJobWithAI",
        data: dataToReview,
      });
      console.log("[Pipeline popup] reviewJobWithAI response:", result);

      if (result?.success) {
        showStatus("success", "Sent to Pipeline for AI review.");
        reviewAIBtn.textContent = "Sent to Pipeline";
        if (result.openURL) {
          await openPipelineURL(result.openURL);
        }
      } else {
        showStatus("error", result?.error || "Failed to open AI review in Pipeline.");
        resetSaveButtons();
      }
    } catch (err) {
      showStatus("error", `Error: ${err.message}`);
      resetSaveButtons();
    }
  }

  async function openPipelineURL(url) {
    if (!url) return;
    if (runtime.tabs?.create) {
      await runtime.tabs.create({ url });
      return;
    }
    window.open(url, "_blank");
  }

  async function doSave(saveForLater) {
    try {
      const dataToSave = getEditedData();
      console.log("[Pipeline popup] sending saveJobToPipeline, saveForLater?", saveForLater);

      const result = await runtime.runtime.sendMessage({
        action: "saveJobToPipeline",
        data: dataToSave,
        saveForLater,
      });
      console.log("[Pipeline popup] saveJobToPipeline response:", result);

      if (result?.success) {
        showStatus("success", saveForLater ? "Saved for later in Pipeline!" : "Saved to Pipeline!");
        saveBtn.textContent = "Saved";
        reviewAIBtn.disabled = true;
        saveForLaterBtn.textContent = saveForLater ? "Queued" : "Save for Later";
        saveBtn.disabled = true;
        saveForLaterBtn.disabled = true;
      } else if (result?.isDuplicate) {
        showStatus("warning", result?.error || "This job is already saved in Pipeline.");
        saveBtn.textContent = "Already Saved";
        reviewAIBtn.textContent = "Already Saved";
        saveForLaterBtn.textContent = "Already Saved";
        saveBtn.disabled = true;
        reviewAIBtn.disabled = true;
        saveForLaterBtn.disabled = true;
      } else {
        showStatus("error", result?.error || "Failed to save. Please try again.");
        resetSaveButtons();
      }
    } catch (err) {
      showStatus("error", `Error: ${err.message}`);
      resetSaveButtons();
    }
  }

  // ---------------------------------------------------------------------------
  // Init
  // ---------------------------------------------------------------------------

  saveBtn.addEventListener("click", () => saveJob(false));
  reviewAIBtn.addEventListener("click", reviewWithAI);
  saveForLaterBtn.addEventListener("click", () => saveJob(true));
  copyJsonBtn.addEventListener("click", copyParsedJson);
  if (jobAlertBtn) jobAlertBtn.addEventListener("click", sendJobAlert);
  if (diagnoseBtn) diagnoseBtn.addEventListener("click", diagnoseNativeHost);
  debugBtn.addEventListener("click", copyDebugPacket);
  domDebugBtn.addEventListener("click", copyDomDebugPacket);
  reExtractBtn.addEventListener("click", () => {
    reExtractBtn.classList.add("hidden");
    extractFromPage(true);
  });
  extractFromPage(false);
})();
