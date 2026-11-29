---
lat:
  mode: how-to
---

# Measure OCR on testimony scans

Measure production host OCR cost on scanned testimony PDFs that failed native text extraction because they carry no text layer.

The probe in [[lib/tasks/testimony_ocr_probe.rake]] (backed by [[lib/sway/testimony_ocr_probe.rb#Sway#TestimonyOcrProbe|Sway::TestimonyOcrProbe]]) is a measurement exception to the no-OCR rule for testimony ([[hearing-fetch-pipeline#Standing constraint: never use MupdfExtractor for testimony]]): it asks the host service to OCR each unscanned attachment, discards the extracted text immediately without printing, logging, or storing it, and never feeds the testimony pipeline. While OCR runs, the host service renders each page of a constituent letter to PNG files in its temporary directory and deletes them afterwards.

## Steps

Run the probe in bounded batches that avoid the nightly attachment retry and any admin-started pipeline run, so neither contends for the host service's single concurrency slot.

1. Deploy the latest application and host service first so `/extract` attaches its `stats` object to every response and the `sway:testimony_ocr_probe` task is available.
2. Do not start a batch that could still run at 02:00 UTC, when [[app/jobs/retry_failed_attachments_job.rb#RetryFailedAttachmentsJob|RetryFailedAttachmentsJob]] starts (see the `production` section of [[config/recurring.yml]]), or after that until the job role's log (`kamal app logs -r job --grep RetryFailedAttachmentsJob`) shows a `[RetryFailedAttachmentsJob] complete` line stamped after that night's 02:00 UTC start. The job shares the host service and creates no `LegislationPipelineRun`, so the probe cannot see it, and a retry that times out behind a probe is never retried.
3. Run a small batch in production using `kamal app exec --reuse 'bin/rails sway:testimony_ocr_probe LIMIT=5'` (following the remote command pattern in [[move-to-a-new-host]]).
4. Keep runs in `LIMIT` batches: roughly 119 scanned attachments at up to 300 seconds each can take about 10 hours in total, and the task stops before the next probe whenever an active `LegislationPipelineRun` exists (or when the host service is unreachable), leaving unprobed scans to resume on later runs. A scan with any `TestimonyOcrProbe` row is skipped, so a scan that failed is retried only when `RETRY_FAILED=1` is added to the command. The summary line ends with `remaining=`, the count of scans with a file on disk still to probe; run batches without `RETRY_FAILED` until it shows `remaining=0`. A `RETRY_FAILED=1` run is a one-off batch: a scan that fails again stays in `remaining`, so read its `failed=` count instead, and running it again re-probes the same failing scans first.
5. Read the measured timings, page counts, CPU, peak memory, and timeout counts on the admin PDF Extraction page filtered to extractor `TestimonyOcrProbe`, backed by the rows documented in [[lat.md/explanation/pdf-extraction-mutool-ocr-fallback#Where extraction measurements are stored]].
