# LFM3-1.7B v0.2.0 on one Apple A18 Pro — identical outputs in 5 of 5 strict-LUT4 matrix runs

**MacBrains Labs ANE Research Records · v0.6.0 · Diagnostic study · December 11–12, 2026 UTC**

Five fresh processes each ran one synthetic first-position input at five compiled context widths. All 50 output files matched the frozen baseline byte for byte. This establishes repeatability for these inputs on this one device. The experiment did not test language quality, speed, power or long-prompt decoding.

**Subject and disclosure.** The lab tested its own [naytewilson/lfm3-1.7b-ane v0.2.0 release](https://github.com/naytewilson/lfm3-1.7b-ane/releases/tag/v0.2.0). This record replaces the November 26 staging in full. It uses a new frozen profile, matrix runner, counted set and OS build. No figures from the earlier staging support this study. The study received internal automated review and has no claim of external peer review or novelty.

Claim scope: same-chip, byte-reproducible on Apple A18 Pro (Mac17,5), macOS 27.3 (build 26C60), CoreML 3610.2.3; ANE execution INFERRED from Core ML compute-plan placement; no novelty claim.

## Claim

On one Apple A18 Pro (Mac17,5), macOS 27.3 (build 26C60), CoreML 3610.2.3, measure whether the published strict-LUT4 LFM3-1.7B Core ML release `naytewilson/lfm3-1.7b-ane` v0.2.0 reproduces byte-identical deterministic matrix outputs across a frozen set of 5 fresh-process same-chip cleanroom matrix runs. Each matrix run executes one fixed synthetic first-position forward invocation for each of the five compiled context bundles (256, 512, 1024, 2048 and 4096 positions) under `cpuAndNeuralEngine` and compares ten output files against the pre-freeze baseline. Separately captured Core ML compute-plan evidence reports 1756 operations with preferred ANE placement and 3511 operations with no preferred device in each context bundle. No novelty claim.

## Results

1. **Byte-identical same-chip reproduction, 5 of 5 counted runs. (PROVEN.)** Every counted fresh-process matrix run completed with exit code 0 and produced ten compared files byte-identical to the frozen pre-freeze baseline: 10/10 identical per run, 50/50 identical overall, 0 differing, 0 missing. The cleanroom verdict is `REPLICATED_SAME_CHIP_BYTE_IDENTICAL`. This is a same-chip result only.
2. **Independent recompute agrees exactly. (PROVEN as documentary recompute.)** The separately written independent recompute reports status `EXACT` for the counted set, including the receipt self-hash, profile hash, run accounting, and all compared output-file hashes. It is a documentary hash/accounting recompute on the run host, not independent execution of the model and not independent scientific replication.
3. **The comparator can fail. (PROVEN as a negative sensitivity control.)** A separately committed control copied counted run-001's ten compared files and flipped the low bit of byte offset 0 in `c256/logits.f32le` (`00` to `01`; file sha256 `8788cbc3eeffec0791d224738af57769498204b3effb2bedf7d211fe1bea3c12` to `df9c7a07be8779893bcaf9cca4b1317048bf3acfc6e03e1f64f619b6bdb2ed12`). The real cleanroom comparator in normal replication mode flagged exactly that file: verdict `NOT_BYTE_IDENTICAL`, 9 identical, 1 differing, 0 missing, process exit 1 (the correct negative-control outcome). The independent control recompute also reported `EXACT` agreement with that flag. The control runner only copies a fixed perturbed dump; it performs no model execution and is not part of the publication counted set.
4. **Core ML compute-plan placement counts are reproducible. (PROVEN as compiler-placement metadata; physical ANE execution only INFERRED.)** For every compiled context bundle, the raw `state_placement` capture reports 1756 operations whose preferred device is Neural Engine and 3511 operations with no preferred device, 5267 operations total. The five captures were re-run on 2026-12-12 with the exact prefreeze capture binary and were byte-identical. A separately written Swift audit recursively enumerated every `MLComputePlan` operation and independently reported the same 1756/3511 split in all five contexts. Compiler placement metadata is not a physical hardware execution trace.
5. **No performance, decode-quality, filled-cache, power, or output-quality result is claimed.** The fixed input is synthetic and first-position only. Cache tensors are allocated at each width but are not filled by a long prompt. Decode-load and filled-cache behavior at positions 256-4096 remain UNKNOWN. Wall-clock times are diagnostic metadata outside the byte-compared outputs and are not performance claims.

## Subjects and release binding

- **Release under test:** `naytewilson/lfm3-1.7b-ane`, tag v0.2.0. The frozen matrix input spec records `assets/SHA256SUMS` sha256 `c72825c8336718538adc0f7017b2414d6c7eea5edb46938b38e6b8e05ab13e1a`.
- **Strict-LUT4 context archives:** c256 `a9b3f866ee589bdeb02e1b25ea283dfabfcad93a01907e912caf9e3949cf366a`; c512 `e66da789940deb8933bfc90b7407377d9c18db30244e89aa8b763a920d22fbde`; c1024 `91d4bcb0a2234dd4a87880d730186b047b730da31973e5ec3bf451f220ef07ed`; c2048 `9f869ebba7961e056813e54eeb80ef7af5ed6ce39cd93f250a6488615e235c2f`; c4096 `b151274754fed55a163a3ca7151e9a2b07b6811297ab56bcf37057417b4f0505`.
- **Compiled-model binding:** the frozen matrix input spec (`spi/lfm3_v060/matrix-input.v0.2.0.json`, sha256 `9279a9bcc41687352668c21bd2143a098277b2f5326279b1ea53f47ddc23fd90`) binds the release archives, extracted source-package files, and recursive compiled `.mlmodelc` file hashes. Its hash is embedded in the counted runner invocation mode, and the counted matrix runner verifies the spec byte hash and every compiled-model byte it reads before execution. Each context's compiled `weights/weight.bin` is 831,054,208 bytes, sha256 `5351b1f460826bdffbedf6cd135deb05276d93b03f9be7d56157c0a76217a183`.
- **Unused public assets:** the public reference runner tar `assets/lfm3-ane-runner-r5-macos-arm64.tar` (sha256 `0279b0ae76e87992fb66dcda6ac2e4c7063e6d8f572b99717aceb2e04d536da6`) is not used by the cleanroom matrix runner. The host embedding table `assets/embed_tokens.bf16.bin` (sha256 `5f1df3bbc564554f48a7fb542f96e745c92e2315c92279944d9e65d234bec4bc`) is not used because the matrix runner feeds fixed synthetic embedding-shaped inputs directly.
- **Input policy:** fixed synthetic single position; binary16 value 1.0 except masks zero; integer fill 1. This is not tokenized language input and does not exercise the tokenizer or embedding-table lookup path.
- **Output policy:** compared files are each context's `result.json` plus raw `logits.f32le` bytes. Timing is not part of the compared outputs.
- **Device:** one Mac reporting `hw.model=Mac17,5`, Apple A18 Pro, macOS 27.3 build 26C60, Core ML 3610.2.3. Device identity is self-reported by the OS and Core ML on the run host and was not independently re-derived.

## Method

- **Matrix runner:** `spi/lfm3_v060/lfm3_v060_matrix_runner.swift` in the v0.6.0 profile line, source-rebuilt by the cleanroom tool from commit `981ade7e8eae6e528b19a3063f26001d75d2fb9e`; source blob sha256 `30c23635a87d1e012732f9cda1d5b584fe91c4e4675d9a54db0723c20aefc504`. The recorded rebuilt runner binary sha256 is `55eaa4ccb7323dbdc98b3ccf60ba12f984b335d9445586ee4d1cc326d14adb04`, identical to the baseline runner binary (`rebuiltMatchesBaselineBinary: true`).
- **Cleanroom tool:** pinned `cleanroom.swift` toolCommit `ed4822b07b3b0831ca1f79c7a711f062165f320a` (commit time 2026-11-17T11:30:53-05:00), run in normal replication mode with five requested runs. Before each run the freeze was reverified. The tool wrote run-started and run-completed events to the device-wide execution log.
- **Frozen profile:** `spi/cleanroom/profiles/lfm3-v060-strict-lut4-matrix-20261211.profile.json`, committed at `d1a505600f9426359b77af80bb499d7ce5a7a613` with committer time 2026-12-10T21:36:59-05:00. Its canonical profileHash is `59b60b02f752d6221fbccc868d4143b81ec437c22b3d7742b5595c32b883b5bf`.
- **Freeze ordering:** freezeTime 2026-12-11T03:47:56Z, after the profile commit and before the first counted run at 2026-12-11T03:54:11.208Z. The SHA-256 of the complete freeze file is `e2808ba9a99365eb8bb2ac98e5cc51cb7662fece1f952be32abe4be2d78da150`. Its canonical self-hash, computed without the `freezeManifestSha256` field, is `3dd2d23c8cad5e081b98b2acebc42fcba7cddf2572aa3df7ca98c68549d8fef9`.
- **Baseline:** one uncounted pre-freeze full-matrix run, kept with the package. `preFreezeRunsNotCounted` is 0 in the counted set because that baseline is outside the post-freeze counted set by design. The baseline index (`baseline-index.json`) binds the ten compared files by sha256.
- **Counted-run accounting:** runCount 5, totalRuns 5. Five fresh processes each measured five context widths, so the set contains 25 context measurements but not 25 fresh processes.

## Counted runs

| run | runStartedAt (UTC) | exit | counted | passed | identical | differing | missing | wall seconds (diagnostic only) |
|---:|---|---:|---|---|---:|---:|---:|---:|
| 1 | 2026-12-11T03:54:11.208Z | 0 | true | true | 10 | 0 | 0 | 5567 |
| 2 | 2026-12-11T05:27:47.186Z | 0 | true | true | 10 | 0 | 0 | 623 |
| 3 | 2026-12-11T05:40:20.787Z | 0 | true | true | 10 | 0 | 0 | 486 |
| 4 | 2026-12-11T05:50:27.284Z | 0 | true | true | 10 | 0 | 0 | 266 |
| 5 | 2026-12-11T05:55:39.164Z | 0 | true | true | 10 | 0 | 0 | 328 |

The run-001 wall-time outlier (5567 s versus 266-623 s for runs 2-5) has UNKNOWN cause. It is outside the byte-compared output files and is not a performance measurement. Concurrent load on the host is not controlled.

The cleanroom receipt file sha256 is `6338c8c079ea01bf98c5a6c6bb7d5941f2a6f4b08a1a818d6f8f8b9d47811c47`; receiptSha256 `9fbcc62593d221848f9edff8e4de4657b0c3d40166e00156e8bc1017a3313541`; receiptSelfHash `fdb2d98974a0673b821b16a41e7c76a633db350c1b8018fbbdfe2a70e5075a0d`. The device-wide append-only execution log for the profile is `execution-log/59b60b02f752d6221fbccc868d4143b81ec437c22b3d7742b5595c32b883b5bf.jsonl`, sha256 `e85acbd8215b792ae15f70b15238839a144fbc7dc7ba3088b8caca0219e08b41`, with runStarted 5, runCompleted 5, startedWithoutCompletion 0, and unparseableLines 0. The e5 bundle-cache listing before the counted set was empty (listing sha256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`).

## Compute-plan evidence

The per-context captures are raw output of `spi/state_placement.swift`, committed at `6ccf7529098fad9577538c8110880a38cf5506ea` (committer time 2026-06-24T00:42:41-04:00, before the freeze). Source sha256 is `4d08c8291c074c6890615e9ef178dcc74a43a1cf1e2816a248179244458ab3bc`; the prefreeze capture binary sha256 is `dbfe853e9b194358945cbef6ae2635f317a95898a3eb714aebfdaae58d71e9d6`.

| context | positions | capture sha256 | independent op-table sha256 | preferred ANE ops | no-preferred-device ops | total ops | preferred-ANE cost weight |
|---|---:|---|---|---:|---:|---:|---:|
| c256 | 256 | `7455e367255865dbfeb1f844eef7dbccce5c3e3608f1505e3689c3422f8f8bc8` | `ebd04885e8ebc46c6c98bb5a20f1938045a93674ebf895984313d35e6db68417` | 1756 | 3511 | 5267 | 0.116 |
| c512 | 512 | `3c6bea0096530019d06d4a8bb23cc4addd4402bb33eb54618bcc545b564bf9be` | `19f0e8ecc1bbf4da91799a22603395e6055cf7ab35848353df0b78a7b7e98c20` | 1756 | 3511 | 5267 | 0.123 |
| c1024 | 1024 | `78586a4b8e60da90f8728b6b40c40800e04e41543ae395979019868943b8f846` | `b706104109973d7358c1e60274f701981fe10396ee5822a663726cfb1ba3177f` | 1756 | 3511 | 5267 | 0.135 |
| c2048 | 2048 | `d0be313661caaf49ede3a9f612df3ac84f784058d2c1e95ce98016b04283c2fe` | `4a52b537d1dca90383704bebbe9ec28e26bfbabce2d5b92e55ac1b78f7fc8ff0` | 1756 | 3511 | 5267 | 0.159 |
| c4096 | 4096 | `3b1df4b25dde7fdee7c78906612c52efd6cce44397be074b5b1a22d1edacc4b6` | `77165eb6dc44a4229ed62b47c973ca1ff12b847cf0c2126ae3833e19e6641696` | 1756 | 3511 | 5267 | 0.204 |

Derivation: `preferredAneOperations` is parsed from each raw capture's `ANE count=` grand-tally line; `noPreferredDeviceOperations` from the `nil count=` line. In all five independent audits the operation-type histogram is identical: 3368 `const` and 143 `ios18.constexpr_lut_to_dense` operations with no preferred device; preferred-ANE operations include 563 `ios18.mul`, 268 `ios18.reshape`, 202 `ios18.slice_by_index`, 154 `ios18.concat`, 154 `ios18.conv`, 138 `ios18.add`, 119 `ios18.layer_norm`, 55 `ios18.transpose`, 44 `ios18.matmul`, 35 `ios18.tanh`, 13 `ios16.reduce_sum`, and 11 `ios18.softmax`. The captures show no `read_state`, `slice_update`, `write_state`, or `coreml_update_state` operations; `ios18.slice_by_index` count is 202, all with preferred ANE placement.

Disclosure: rebuilding `state_placement.swift` with `swiftc -O` produced binary sha256 `43fb7a5860d0c9398e3338ac5f89240a208559441d4e67c3886af47a1d512a50`, not the prefreeze binary hash; Swift linker output is not byte-reproducible here. The exact prefreeze binary hash is recorded, the same binary re-produced byte-identical captures on 2026-12-12, and the separately written audit agrees with the counts. This limitation does not alter the raw capture evidence, but it is not hidden.

`planSummary` is empty in every counted run receipt because the matrix runner does not emit the cleanroom tool's full plan-summary log format. That is why the compute-plan evidence is a separately captured, frozen-release-bound artifact rather than a field copied from the run receipts.

## Comparator control evidence

The control profile `comparator-control.profile.json` has file sha256 `b7627563049c9709308aee264a8acc2adedee65e0e1c7e353442247c711f8984` and profileHash `47acdfef9d60bbfb9b8483242019cb04d02070e1d9237d03c6d9887e9458c6b3`. It was committed at `07b84036d990b793ef1352312f7846688ce8fc1e` before its single control execution at 2026-12-12T12:37:12.609Z. The synthetic copy runner source sha256 is `04999e4606df22f8b48b6ff56dc5f1addfff6348277f2eb33517473fc271b8c2`, committed at `78b91ea5e047558b8ab34a8770a3188d4c452bf4`.

The wrapped control receipt artifact sha256 is `7a0c4559cc9f1b90830667ae2855b9f141f1a3acaa52c005a3d93b075df63a82`; the wrapped independent-control-recompute artifact sha256 is `f76630aefbc7afca0d64457ff2649d8a3be03f04d57de6f2dde73f5cdd482fcc`. The control execution log `execution-log/47acdfef9d60bbfb9b8483242019cb04d02070e1d9237d03c6d9887e9458c6b3.jsonl` has sha256 `b4074bad8122883cf0d430f3f60aeb9799dce163267cd89a0efa1108f1dc1ef7` and records one counted control run started and completed. The control is evidence about comparator sensitivity only.

## Verification evidence

- **Internal round-2 review bundle:** `review/bundle.json`, sha256 `e99f1d81b15e4e39cb3b55c3fa1113709eb1568cddd756408451faa851fbc125`, finding `finding:ce591cbe9305edd0e859e981ac7a169aca3fc7d4`, policy digest `bac3cc4d2aa17eb259fe9ee191e1f614adc23cd666f11a11ea0354a7e06f4cbf`. Supplementary evidence was attached after the original production intake bundle (`f79c9f6b4182da35ae43c15fa2eaf18cd626d086ad19d9f7e43414adff3211c3`) by the lane-local bundle builder; the attachment is declared in `supplementary-evidence-checks.json` and in the bundle's `supplementaryEvidenceAttachment` object.
- **Production reviews:** evidence_reviewer (`opencode-go/deepseek-v4.1-flash`) verdict `include`, score 0.80, receipt digest `cbb798c99d43876c83b17e97a774ba9f0b76f4f468fe0f6a261fe0b55bd699f9`; skeptical_reviewer (`opencode-go/glm-5.3`) verdict `include`, score 0.84, receipt digest `bb65566c7bb35b5ed9dff67f66be440f1891b4ed12a3f4f70e46b2543eed3e3a`. Both receipts are bound to the round-2 bundle hash and policy digest, use distinct attested provider sessions/models, and remain in the internal handoff with their raw results and inputs. The public package includes the assessment and omits provider session data.
- **Diagnostic assessment:** state `eligible`, reasons empty, assessmentDigest `165f21ea6aa7fc4fc388a8b9fcc86d06e6ff9be6fd1ff821ab92779482bb35eb`. `publicationAuthorized` remains false: eligibility is not publication authorization. The separate final decision is recorded in the archive attestation.
- **Neo cleanroom probe tier against main archive 45be55c3b5b41f585fed11bcf300c726ecc838fd:** TOTAL pass=7 fail=0 superseded=2 skipped=0 probe-files=9. The two superseded original probes are the recorded PR265 supersession chain; their `.v2` successors passed.
- **Neo ANERECore probe tier against the same main archive:** TOTAL pass=57 fail=0 info=3 tool=4 superseded=2 probe-files=64, finished 2026-12-11T06:58:51Z. Required regression probe `pr263-A-r3-08-regression-batch-confirm` passed with rc=0. Swift probe source SHA-256 `e067de83ff2a32363c69dbe762b1fdf46b5965148b5c9566c76e4a9eff362f55`. Captured output SHA-256 `429acca04a7c05fca86d99856a34501f897bb4781bd26b5b480eae032f8f7d2d`.
- **Dell probe-area run:** the full Dell probe-area output is attached at the manager-handoff layer rather than embedded in the static input manifest. Its output necessarily names the research-automation commit under test; embedding it as a commit-input would create a circular commit dependency. The handoff manifest binds the exact final commit to the attached probe-run hash.
- **ANERECore feature-branch divergence:** a separate ANERECore run against the v0.6.0 counted-input feature-line archive failed 54 probes (pass=3 fail=54). This is tooling divergence evidence, not a model-output result. The tier summary is included under `evidence/anerecore-feature-branch-divergence/`. The main archive result applies only to that archive.

## Disclosures and honest limits

1. Same-chip only: one device, one OS build, one Core ML version. This is not cross-device replication.
2. ANE execution is INFERRED from Core ML `MLComputePlan` preferred-device placement. It is not physically traced, and 3511 operations per context bundle have no preferred device reported.
3. Fixed synthetic first-position inputs only. The profile does not measure tokenizer or embedding-table execution, autoregressive decode quality, filled-cache decode at positions 256-4096, output quality, power or ANE rail activity, or cross-device replication.
4. Five fresh-process matrix runs times five context widths are 25 context measurements, not 25 separate fresh processes.
5. The baseline is one uncounted same-lab pre-freeze full-matrix run. Byte comparison is to that baseline, not to an external oracle.
6. The implementation-independent recompute is documentary: it re-hashes and checks the evidence on the run host. It is not independent scientific replication or a second implementation of the model.
7. The pinned cleanroom line used for counted runs (`ed4822b0`) predates input-gate hardening present on main. The feature-line archive failed the reviewer cleanroom tier including input-gate controls. Its ANERECore tier passed 3 probes and failed 54. Neither tier measures the matrix outputs. In contrast, the separate main archive `45be55c3` passed that tier and the full ANERECore tier. The counted matrix runner verifies the frozen input-spec byte hash and every compiled-model byte it reads, and independent recompute is EXACT, but the input-gate gap remains a real tooling limitation.
8. `state_placement` rebuilt-binary non-reproducibility is disclosed in the compute-plan section.
9. Device identity is OS/Core ML self-reported on the run host, not independently re-derived.
10. Wall-clock timing is diagnostic only. The run-001 outlier cause is UNKNOWN.
11. Prior-art coverage is a manual first-pass search (6 completed of 6 planned queries, pages not read in full). It is INCONCLUSIVE and novelty is UNCLAIMED.
12. Release equivalence is hash-bound through the frozen matrix-input spec, release archive hashes, and the recorded SHA256SUMS hash; the publication manager matched all eight filenames and SHA-256 digests against the GitHub release metadata on December 12, 2026 (see `evidence/github-release-digests.json`). This comparison did not download the model weights again.
13. The ANE ledger is not relied upon for any claim in this record. No ANE-rail, power, decode-rate, or ledger-derived performance figure is claimed.
14. The package does not ship model weights as a convenience copy; the release bytes are bound by the frozen input spec and release hashes.
15. The single rebuilt runner hash is bound at set level. Individual result files do not repeat the binary hash.

## Prior art

The prior-art evidence completed 6 of 6 planned manual first-pass queries. No result found measures this exact published strict-LUT4 release under this exact frozen five-context deterministic matrix profile on this exact OS build; that observation is not a novelty claim. Coverage remains INCONCLUSIVE because the search was manual and pages were not read in full. Priority and novelty are UNCLAIMED.

## Checking this record

From the extracted package directory, run `sha256sum -c FILES.sha256` (or `shasum -a 256 -c FILES.sha256` on macOS), then `node verify-matrix.mjs`. The second check compares the 50 outputs with their baseline files, checks the log, validates the release digests against the frozen spec, and checks plan counts and the comparator control. These checks require no model download.

- `counted-set/` and `baseline-run/` contain the matrix runner source, committed profile, freeze, set receipt and raw results. The executable stays in the internal archive.
- `execution-log/` contains the two profile-specific device logs. The published profile and scientific receipts retain their original experiment paths for hash verification.
- `evidence/` contains the matrix input spec, baseline index, independent recompute, comparator evidence, plan captures, audit tables, prior-art search, probe summaries and regression output.
- `review/assessment.json` records the diagnostic gate. Internal review inputs, provider transcripts, machine administration logs and unrelated corpus listings stay in the private handoff. The public file manifest covers only the files shipped here.
