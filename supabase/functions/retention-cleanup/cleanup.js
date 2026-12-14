// Shared with Node fixture tests. Database claims serialize against attachment;
// physical deletion always uses Storage API, followed by explicit acknowledgement.
export async function runCleanup(client, { dryRun = true, maxBatches = 12 } = {}) {
 const summary = { dryRun, objectsDeleted: 0, batches: 0, failures: [] };
 const rpc = async (name, args) => { const { data, error } = await client.rpc(name, args); if (error) throw error; return data; };
 if (dryRun) return { ...summary, plan: await rpc('retention_plan', { p_dry_run: true }) };
 for (let batch = 0; batch < maxBatches; batch++) {
  const plan = await rpc('retention_plan', { p_dry_run: false });
  if (!plan.paths.length) break;
  const byBucket = new Map();
  for (const item of plan.paths) {
   const bucket = item.bucket_id || 'session-photos';
   if (!byBucket.has(bucket)) byBucket.set(bucket, new Set());
   byBucket.get(bucket).add(item.storage_path);
  }
  let failed = false;
  for (const [bucket, values] of byBucket) {
   const paths = [...values];
   const { error } = await client.storage.from(bucket).remove(paths);
   if (error) { summary.failures.push(error.message); failed = true; break; }
   await rpc('retention_ack', { p_paths: paths, p_buckets: paths.map(() => bucket) });
   summary.objectsDeleted += paths.length;
  }
  if (failed) break;
  summary.batches++;
 }
 // Successfully removed sessions can finalize even if another batch failed.
 summary.database = await rpc('retention_finalize');
 return summary;
}
