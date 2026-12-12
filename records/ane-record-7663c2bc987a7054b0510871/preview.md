# LFM3-1.7B v0.2.0 on one Apple A18 Pro — identical outputs in 5 of 5 strict-LUT4 matrix runs

MacBrains Labs ANE Research Records · v0.6.0 · Diagnostic study

Five fresh processes on a single Apple A18 Pro each ran the first forward pass with fixed synthetic tensors at each of five compiled widths (256, 512, 1024, 2048 and 4096). All 50 files matched the frozen baseline byte for byte. Each Core ML plan reports 1,756 operations with a Neural Engine preference and 3,511 without a preferred device. Placement is compiler metadata. Physical execution is inferred. This study covers one device and makes no performance, quality, power or novelty claim.

[Read the full record](package/LFM3_v060_Research_Record.md) · [Model release](https://github.com/naytewilson/lfm3-1.7b-ane/releases/tag/v0.2.0)

## Scope

same-chip, byte-reproducible on Apple A18 Pro (Mac17,5), macOS 27.3 (build 26C60), CoreML 3610.2.3; ANE execution INFERRED from Core ML compute-plan placement; no novelty claim

## Evidence and limits

- The lab measured its own strict-LUT4 model release, naytewilson/lfm3-1.7b-ane v0.2.0. The OS and Core ML reported the device identity.
- The five runs cover 25 context measurements. One pre-freeze baseline and one separately profiled comparator control are outside the five runs. The comparator detected the one altered byte.
- The independent recomputation checked hashes and accounting on the same host. No second laboratory or device replicated the experiment.
- The first invocation used a fixed pattern of ones with zero masks, including synthetic cache inputs. It did not represent a real token at position zero. Tokenization, embedding lookup, long prompts, filled caches, autoregressive decoding, speed, power and quality remain outside scope. The cause of the first timing outlier is unknown.
- The counted cleanroom tool predates stricter input checks. The historical feature archive failed input-gate tests and 54 ANERECore probes. The separate 45be55c3 archive passed all 57 current ANERECore probes and seven current cleanroom probes. The matrix runner checked the frozen spec and compiled bytes.
- The matrix runner rebuilt byte for byte. Rebuilding the plan-capture tool produced a different binary. Repeating the captures with the original binary gave identical results, and a separate audit agreed on the counts.
- The preliminary six-query literature search was inconclusive. This is an internal diagnostic study without external peer review.

## Reproduction

From the package directory, verify FILES.sha256 and run node verify-matrix.mjs. The checks use the stored evidence without downloading weights. All five counted processes passed. Each produced five result files and five raw logit files.

| Identifier | SHA-256 |
|---|---|
| Frozen profile | `59b60b02f752d6221fbccc868d4143b81ec437c22b3d7742b5595c32b883b5bf` |
| Review handoff | `7663c2bc987a7054b051087123614152064e11437f8a5029a353878d7fd01ff3` |
| Research record | `b97345084c03213e279c3a8153b0fe59f6d561bc91b01873f2646d7ec9dd1486` |
| Public file list | `c0a3cdb1bba000e25e28f971a7d40e0b27004c4821c53311f841dfa5a2126f9a` |
| Evidence archive | `1f0efd9cc7fa1f2c736abd48066c1ae2a1c70888b19a69615e1ff4cab2c25f9b` |
