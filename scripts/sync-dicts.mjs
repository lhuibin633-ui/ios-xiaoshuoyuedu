/**
 * 将 ../ios-novel-reader/src/dict-data.js 中的 10 份离线 OpenCC 词库
 * 无损导出为 iOS App Bundle 资源 QingYue/Resources/Dictionaries/opencc_dicts.json。
 *
 * 用法：node scripts/sync-dicts.mjs [dict-data.js 路径] [输出 JSON 路径]
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const appRoot = path.resolve(__dirname, '..');
const srcPath = process.argv[2]
  ? path.resolve(process.argv[2])
  : path.resolve(appRoot, '..', 'ios-novel-reader', 'src', 'dict-data.js');
const outPath = process.argv[3]
  ? path.resolve(process.argv[3])
  : path.join(appRoot, 'QingYue', 'Resources', 'Dictionaries', 'opencc_dicts.json');

const mod = await import(pathToFileURL(srcPath).href);

const payload = {
  norm: mod.DICT_NORM ?? '',
  tsPhrases: mod.DICT_TS_PHRASES ?? '',
  tsChars: mod.DICT_TS_CHARS ?? '',
  twPhrasesRev: mod.DICT_TW_PHRASES_REV ?? '',
  twVarPhrasesRev: mod.DICT_TW_VAR_PHRASES_REV ?? '',
  twVarRev: mod.DICT_TW_VAR_REV ?? '',
  hkPhrasesRev: mod.DICT_HK_PHRASES_REV ?? '',
  hkVarPhrasesRev: mod.DICT_HK_VAR_PHRASES_REV ?? '',
  hkVarRev: mod.DICT_HK_VAR_REV ?? '',
  extraModern: mod.DICT_EXTRA_MODERN ?? '',
};

for (const [key, value] of Object.entries(payload)) {
  if (typeof value !== 'string' || value.length === 0) {
    throw new Error(`Missing or empty dictionary key: ${key}`);
  }
}

fs.mkdirSync(path.dirname(outPath), { recursive: true });
const json = JSON.stringify(payload);
fs.writeFileSync(outPath, json, 'utf8');
const kb = (Buffer.byteLength(json, 'utf8') / 1024).toFixed(1);
console.log(`Synced 10 OpenCC dictionaries to ${outPath} (${kb} KB)`);
