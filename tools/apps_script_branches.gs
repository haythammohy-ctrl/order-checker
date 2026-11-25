/**
 * مزامنة أسماء الفروع من شيت Google إلى Supabase، بتشتغل جوه Google كل 15 دقيقة (من غير جهازك).
 *
 * التركيب (مرة واحدة):
 * 1) افتح الشيت > Extensions > Apps Script، والصق الملف ده.
 * 2) عدّل CONFIG تحت: اسم التاب (SHEET_NAME) وعنوان عمود الأوردر (ST_HEADER) وعمود الفرع (STORE_HEADER)
 *    زي ما هما مكتوبين في الصف الأول، وعنوان مشروع Supabase.
 * 3) Project Settings > Script properties: أضف
 *      SUPABASE_ANON_KEY  = المفتاح العام (publishable / anon) بتاع المشروع
 *      BRANCHES_SECRET    = نتيجة:  select value from public.app_settings where key = 'branches_secret';
 * 4) شغّل installTrigger() مرة واحدة (بيطلب صلاحيات)، وبعدين syncBranches() مرة للتجربة.
 *
 * المفتاح العام + السر مفيهمش صلاحية غير إنهم يكتبوا أسماء الفروع. مفيش service_role هنا.
 */
const CONFIG = {
  SHEET_NAME: 'Store Transfers',
  ST_HEADER: 'ST',
  STORE_HEADER: 'Store',
  SUPABASE_URL: 'https://eprbnruedbslsotrillo.supabase.co',
  BATCH: 500,
  RESCAN_ROWS: 500, // نعيد قراءة آخر صفوف عشان لو اتصلّح اسم فرع
};

function syncBranches() {
  const props = PropertiesService.getScriptProperties();
  const anon = props.getProperty('SUPABASE_ANON_KEY');
  const secret = props.getProperty('BRANCHES_SECRET');
  if (!anon || !secret) throw new Error('حط SUPABASE_ANON_KEY و BRANCHES_SECRET في Script properties');

  const sh = SpreadsheetApp.getActive().getSheetByName(CONFIG.SHEET_NAME);
  if (!sh) throw new Error('مفيش تاب اسمه ' + CONFIG.SHEET_NAME);
  const lastRow = sh.getLastRow();
  const lastCol = sh.getLastColumn();
  const header = sh.getRange(1, 1, 1, lastCol).getValues()[0].map(function (h) {
    return String(h).trim().toLowerCase();
  });
  const stCol = header.indexOf(CONFIG.ST_HEADER.toLowerCase()) + 1;
  const storeCol = header.indexOf(CONFIG.STORE_HEADER.toLowerCase()) + 1;
  if (!stCol || !storeCol) {
    throw new Error('مش لاقي العمودين. العناوين الموجودة: ' + header.join(' | '));
  }

  const done = Number(props.getProperty('LAST_ROW') || 1);
  if (lastRow <= done && done > 1) {
    // مفيش صفوف جديدة، بس نعيد قراءة آخر صفوف
  }
  const from = Math.max(2, done + 1 - CONFIG.RESCAN_ROWS);
  if (lastRow < from) return;
  const n = lastRow - from + 1;
  const st = sh.getRange(from, stCol, n, 1).getValues();
  const store = sh.getRange(from, storeCol, n, 1).getValues();

  const byOrder = {}; // آخر قيمة لكل أوردر
  for (let i = 0; i < n; i++) {
    const o = String(st[i][0]).trim().toUpperCase();
    const s = String(store[i][0]).trim();
    if (o && s) byOrder[o] = s;
  }
  const rows = Object.keys(byOrder).map(function (o) {
    return { order_no: o, store_name: byOrder[o] };
  });

  for (let i = 0; i < rows.length; i += CONFIG.BATCH) {
    const res = UrlFetchApp.fetch(CONFIG.SUPABASE_URL + '/rest/v1/rpc/import_branches', {
      method: 'post',
      contentType: 'application/json',
      headers: { apikey: anon },
      payload: JSON.stringify({ p_secret: secret, p_rows: rows.slice(i, i + CONFIG.BATCH) }),
      muteHttpExceptions: true,
    });
    if (res.getResponseCode() >= 300) {
      throw new Error('فشل الرفع ' + res.getResponseCode() + ': ' + res.getContentText().slice(0, 300));
    }
  }
  props.setProperty('LAST_ROW', String(lastRow));
  console.log('اترفع ' + rows.length + ' أوردر، لحد الصف ' + lastRow);
}

function installTrigger() {
  ScriptApp.getProjectTriggers().forEach(function (t) {
    if (t.getHandlerFunction() === 'syncBranches') ScriptApp.deleteTrigger(t);
  });
  ScriptApp.newTrigger('syncBranches').timeBased().everyMinutes(15).create();
}

// لو عايز تعيد المزامنة من الأول
function resetSync() {
  PropertiesService.getScriptProperties().deleteProperty('LAST_ROW');
}
