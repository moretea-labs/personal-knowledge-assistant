/// <reference types="node" />
import { existsSync, watch } from 'node:fs';
import { resolve, sep } from 'node:path';
const IGNORED_WATCH_SEGMENTS = new Set([
    '.git',
    'node_modules',
    '.build',
    '.forge',
    '.tmp',
    'DerivedData',
]);
function isIgnoredWatchFilename(root, filename, excludes) {
    if (!filename)
        return false;
    const rel = String(filename);
    const parts = rel.split(/[\\/]+/).filter(Boolean);
    for (const part of parts) {
        if (IGNORED_WATCH_SEGMENTS.has(part))
            return true;
    }
    const base = parts[parts.length - 1] ?? '';
    if (base === '.DS_Store'
        || base === 'knowledge.db'
        || base.endsWith('-wal')
        || base.endsWith('-shm')
        || base.endsWith('.log')
        || base.endsWith('.swp')
        || base.endsWith('.tmp')) {
        return true;
    }
    if (excludes.length > 0) {
        const full = resolve(root, rel);
        for (const ex of excludes) {
            if (full === ex || full.startsWith(ex + sep))
                return true;
        }
    }
    return false;
}
/** Coalesce filesystem bursts without losing changes during an index refresh. */
export class KnowledgeWatcher {
    cfg;
    onChange;
    watchers = [];
    debounce;
    periodic;
    active = false;
    generation = 0;
    refreshing = false;
    queued = false;
    constructor(cfg, onChange) {
        this.cfg = cfg;
        this.onChange = onChange;
    }
    start() {
        if (this.active)
            return this;
        this.active = true;
        const generation = ++this.generation;
        const schedule = () => {
            if (!this.active || generation !== this.generation)
                return;
            clearTimeout(this.debounce);
            this.debounce = setTimeout(() => {
                this.debounce = undefined;
                if (this.active && generation === this.generation)
                    void this.refresh();
            }, 750);
        };
        const enabledRoots = this.cfg.sourceRoots.filter(x => x.enabled !== false);
        for (const source of enabledRoots) {
            if (!existsSync(source.root))
                continue;
            const nestedExcludes = enabledRoots
                .filter(x => x.id !== source.id && resolve(x.root).startsWith(resolve(source.root) + sep))
                .map(x => resolve(x.root));
            const configuredExcludes = (source.exclude || []).map((x) => resolve(source.root, x));
            const excludes = [...nestedExcludes, ...configuredExcludes];
            try {
                const watcher = watch(source.root, { recursive: true }, (_eventType, filename) => {
                    if (isIgnoredWatchFilename(source.root, filename, excludes))
                        return;
                    schedule();
                });
                // Provider disappearance or permission changes fall back to periodic sync.
                watcher.on('error', () => watcher.close());
                this.watchers.push(watcher);
            }
            catch { /* unsupported or temporarily unavailable root */ }
        }
        this.periodic = setInterval(() => {
            if (this.active && generation === this.generation)
                void this.refresh();
        }, 5 * 60_000);
        this.periodic.unref?.();
        return this;
    }
    async refresh() {
        if (!this.active)
            return;
        if (this.refreshing) {
            this.queued = true;
            return;
        }
        this.refreshing = true;
        try {
            do {
                this.queued = false;
                try {
                    await this.onChange();
                }
                catch { /* retry on subsequent change or periodic sync */ }
            } while (this.active && this.queued);
        }
        finally {
            this.refreshing = false;
        }
    }
    stop() {
        this.active = false;
        ++this.generation;
        this.queued = false;
        clearTimeout(this.debounce);
        clearInterval(this.periodic);
        this.debounce = undefined;
        this.periodic = undefined;
        for (const watcher of this.watchers) {
            try {
                watcher.close();
            }
            catch { /* already closed */ }
        }
        this.watchers = [];
    }
}
