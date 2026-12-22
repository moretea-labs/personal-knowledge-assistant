// @ts-nocheck
import { readFile } from 'node:fs/promises';
import { extname } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
const execFileAsync = promisify(execFile);
function stripXml(x) { return x.replace(/<w:tab\/>/g, '\t').replace(/<w:br\/>/g, '\n').replace(/<\/w:p>/g, '\n').replace(/<[^>]+>/g, ' ').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/\s+\n/g, '\n').replace(/[ \t]{2,}/g, ' ').trim(); }
async function command(cmd, args) {
    try {
        const { stdout } = await execFileAsync(cmd, args, { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
        return String(stdout ?? '');
    }
    catch {
        return '';
    }
}
async function unzipEntry(path, entry) { return command('unzip', ['-p', path, entry]); }
export function splitSections(text) {
    const lines = text.split(/\r?\n/);
    const sections = [];
    let heading = '';
    let buf = [];
    let offset = 0;
    const flush = () => { const t = buf.join('\n').trim(); if (t)
        sections.push({ heading: heading || undefined, text: t, startOffset: offset, endOffset: offset + t.length }); offset += t.length + 1; buf = []; };
    for (const line of lines) {
        if (/^#{1,6}\s+/.test(line)) {
            flush();
            heading = line.replace(/^#{1,6}\s+/, '').trim();
        }
        else
            buf.push(line);
    }
    flush();
    if (!sections.length && text.trim())
        sections.push({ text: text.trim(), startOffset: 0, endOffset: text.trim().length });
    return { text, sections, metadata: {} };
}
export async function parseDocument(path, opts) {
    const ext = extname(path).toLowerCase();
    if (['.md', '.markdown', '.txt', '.json', '.csv', '.tsv', '.yaml', '.yml', '.html', '.htm', '.log'].includes(ext)) {
        let t = await readFile(path, 'utf8');
        if (ext === '.html' || ext === '.htm')
            t = t.replace(/<script[\s\S]*?<\/script>/gi, ' ').replace(/<style[\s\S]*?<\/style>/gi, ' ').replace(/<[^>]+>/g, ' ');
        return splitSections(t);
    }
    if (ext === '.pdf') {
        const maxPages = opts?.pdfMaxPages ?? 200;
        const t = await command('pdftotext', ['-f', '1', '-l', String(maxPages), '-layout', path, '-']);
        if (t && t.trim().length > 0) {
            const parsed = splitSections(t);
            return { ...parsed, metadata: { ...parsed.metadata, pdfIndexScope: 'pdf_native', pdfMaxPages: maxPages } };
        }
        if (opts?.pdfOcrEnabled && opts?.pdfOcrFallback) {
            const ocrText = await opts.pdfOcrFallback(path, maxPages);
            if (ocrText && ocrText.trim().length > 0) {
                const parsed = splitSections(ocrText);
                return { ...parsed, metadata: { ...parsed.metadata, pdfIndexScope: 'pdf_ocr', pdfMaxPages: maxPages } };
            }
        }
        return { text: '', sections: [], metadata: { pdfIndexScope: 'metadata_only', parserWarning: 'pdftotext unavailable or PDF has no native text' } };
    }
    if (ext === '.docx') {
        const xml = await unzipEntry(path, 'word/document.xml');
        return splitSections(stripXml(xml));
    }
    if (ext === '.pptx') {
        const list = (await command('unzip', ['-Z1', path])).split(/\r?\n/).filter(x => /^ppt\/slides\/slide\d+\.xml$/.test(x)).sort();
        const pages = await Promise.all(list.map(async (e, i) => ({ page: i + 1, text: stripXml(await unzipEntry(path, e)) })));
        return { text: pages.map(x => x.text).join('\n\n'), sections: pages, metadata: { slideCount: pages.length } };
    }
    if (ext === '.xlsx') {
        const shared = stripXml(await unzipEntry(path, 'xl/sharedStrings.xml'));
        const sheets = (await command('unzip', ['-Z1', path])).split(/\r?\n/).filter(x => /^xl\/worksheets\/sheet\d+\.xml$/.test(x)).sort();
        const texts = await Promise.all(sheets.map(async (e, i) => `Sheet ${i + 1}\n${stripXml(await unzipEntry(path, e))}`));
        return splitSections([shared, ...texts].join('\n'));
    }
    return { text: '', sections: [], metadata: { unsupported: true } };
}
export const supportedExtensions = new Set(['.md', '.markdown', '.txt', '.json', '.csv', '.tsv', '.yaml', '.yml', '.html', '.htm', '.log', '.pdf', '.docx', '.pptx', '.xlsx']);
