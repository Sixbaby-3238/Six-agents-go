#!/usr/bin/env node
// Standalone Headless Six-agents-go Daemon CLI.
// Never prints bearer tokens to stdout; local PC thin clients read owner-token.json (mode 0600).

import { homedir } from 'node:os';
import { join } from 'node:path';
import { startSixDaemon } from '../lib/six-daemon.js';

function parseArgs(argv) {
  const opts = {
    host: '127.0.0.1',
    port: 0,
    dataRoot: join(homedir(), '.six-agents-go'),
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--host' && argv[i + 1]) opts.host = argv[++i];
    else if (arg === '--port' && argv[i + 1]) opts.port = Number(argv[++i]) || 0;
    else if (arg === '--data-root' && argv[i + 1]) opts.dataRoot = argv[++i];
  }
  return opts;
}

const opts = parseArgs(process.argv.slice(2));
const daemon = await startSixDaemon(opts);

process.stdout.write(`six-agents-daemon listening on ${daemon.url} (pid ${process.pid})\n`);

const shutdown = async () => {
  await daemon.close();
  process.exit(0);
};
process.once('SIGINT', shutdown);
process.once('SIGTERM', shutdown);
