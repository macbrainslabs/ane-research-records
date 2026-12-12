// Run from an extracted package. This reads the artifacts without executing model or probe binaries.
import assert from 'node:assert/strict';
import {readFileSync as bytes, readdirSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {basename} from 'node:path';
const read = p => bytes(p, 'utf8');
const json = p => JSON.parse(read(p));
const hash = b => createHash('sha256').update(b).digest('hex');
const equal = assert.deepEqual;
const receipt = json('counted-set/cleanroom-receipt.json');
const profile = '59b60b02f752d6221fbccc868d4143b81ec437c22b3d7742b5595c32b883b5bf';
equal(receipt.profileHash, profile);
equal(receipt.crossDeviceReplication, false);
equal(receipt.runAccounting.countedRuns, 5);
equal(receipt.runAccounting.totalRuns, 5);
equal(receipt.runs.length, 5);
const log = read('execution-log/'+profile+'.jsonl').trim().split('\n').map(line=>JSON.parse(line));
equal(log.length,10);
const baseline = json('evidence/baseline-index.json').files;
const widths = [256,512,1024,2048,4096];
const expected = widths.flatMap(c=>['c'+c+'/logits.f32le','c'+c+'/result.json']).sort();
equal(baseline.map(f=>f.path).sort(),expected);
const list = dir => readdirSync(dir).flatMap(c=>readdirSync(dir+'/'+c).map(f=>c+'/'+f)).sort();
equal(list('baseline-run/dump'),expected);
const stable = x => Array.isArray(x) ? x.map(stable) :
  x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map(k=>[k,stable(x[k])])) : x;
const digest = x => hash(JSON.stringify(stable(x)));
const {freezeManifestSha256:freeze,...body} = json('counted-set/freeze-manifest.json');
equal(digest(body),freeze);
equal(freeze,receipt.freeze.freezeManifestSha256);
equal(digest(json('counted-set/committed-profile.json')),profile);
const {receiptSelfHash,...signed}=receipt;
equal(digest(signed),receiptSelfHash);
const {receiptSha256,...core}=signed;
equal(digest(core),receiptSha256);
equal(hash(bytes('counted-set/build/lfm3_v060_matrix_runner.swift')),receipt.build.sourceBlobSha256['spi/lfm3_v060/lfm3_v060_matrix_runner.swift']);
equal(receipt.build.rebuiltRunnerSha256,receipt.build.baselineRunnerSha256);
equal(hash(bytes('evidence/baseline-index.json')),json('evidence/independent-recompute.json').baselineIndexSha256);
for (let i=0;i<5;i++) {
  const num=i+1, dir='run-00'+num, run=receipt.runs[i];
  const [start,end]=log.slice(2*i,2*i+2);
  equal([run.index,run.counted,run.passed],[num,true,true]);
  equal([start.kind,end.kind,end.runIndex,end.exitCode,end.byteIdentical],['run_started','run_completed',num,0,true]);
  equal(start.outDir,end.outDir);
  equal(start.profileCommit,receipt.freeze.profileCommit);
  equal(start.toolCommit,receipt.freeze.toolCommit);
  if (end.passed!==undefined) equal(end.passed,true);
  assert(Date.parse(run.runStartedAt)>Date.parse(json('counted-set/freeze-manifest.json').freezeTime));
  for (const event of [start,end]) {
    equal([event.profileHash,event.counted,start.frozen,event.runStartedAt,basename(event.outDir),event.freezeManifestSha256],
          [profile,true,true,run.runStartedAt,dir,freeze]);
  }
  const root='counted-set/'+dir+'/dump';
  equal(list(root),expected);
  for (const f of baseline) {
    const ref=bytes('baseline-run/dump/'+f.path);
    equal(hash(ref),f.sha256);
    assert(ref.equals(bytes(root+'/'+f.path)),dir+'/'+f.path+' differs');
  }
}
const spec=json('evidence/matrix-input.v0.2.0.json');
const remote=json('evidence/github-release-digests.json');
equal(remote.tag,spec.release.tag);
equal(remote.url,'https://github.com/'+spec.release.repository+'/releases/tag/'+spec.release.tag);
const assets=[...spec.contexts.map(c=>c.archive),spec.runnerTarAsset,spec.embeddingAsset,
  {path:spec.release.sha256sumsPath,sha256:spec.release.sha256sumsSha256}];
equal(remote.assets.length,8);
equal(remote.assets.map(a=>a.name+' '+a.digest).sort(),assets.map(a=>basename(a.path)+' sha256:'+a.sha256).sort());
for (const width of widths) {
  const c='c'+width, fn='computeplan-'+c+'.txt';
  const plan=read('evidence/computeplan-captures/'+fn);
  equal(plan,read('evidence/computeplan-revalidation/'+fn));
  assert.match(plan,/^\s*ANE count=1756\s/m);
  assert.match(plan,/^\s*nil count=3511\s/m);
  const audit=json('evidence/computeplan-independent-audit/audit-'+c+'.json');
  equal(audit.totalOperations,5267);
  equal(audit.deviceCounts,{neuralEngine:1756,none:3511});
}
const neg=json('evidence/comparator-control-recompute.json').result;
equal([neg.status,neg.recomputedVerdict,neg.identicalFileCount,neg.differingFileCount,neg.missingFileCount],['EXACT','NOT_BYTE_IDENTICAL',9,1,0]);
const test=bytes('counted-set/run-001/dump/c256/logits.f32le');
test[0]^=1;
equal(hash(test),'df9c7a07be8779893bcaf9cca4b1317048bf3acfc6e03e1f64f619b6bdb2ed12');
const rec=json('evidence/independent-recompute.json');
equal(rec.status,'EXACT');
equal(rec.cleanroomReceiptSelfHash,receipt.receiptSelfHash);
const probe='evidence/anerecore-main/tier/pr263-A-r3-08-regression-batch-confirm';
equal(read(probe+'.rc').trim(),'0');
equal(hash(bytes(probe+'.out')),'429acca04a7c05fca86d99856a34501f897bb4781bd26b5b480eae032f8f7d2d');
console.log('Verified 5 runs, 50 identical files, 8 release digests, 5 plan comparisons, comparator control and regression output.');
