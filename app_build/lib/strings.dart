import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// اللغة الحالية: 'ar' (عربية فصحى) أو 'en' (English US). بتتحفظ على الجهاز.
class Lang extends ChangeNotifier {
  Lang._();
  static final Lang i = Lang._();

  String code = 'ar';
  bool get isAr => code == 'ar';
  TextDirection get dir => isAr ? TextDirection.rtl : TextDirection.ltr;

  Future<void> load() async {
    try {
      final c = (await SharedPreferences.getInstance()).getString('lang');
      if (c == 'ar' || c == 'en') code = c!;
    } catch (_) {}
  }

  Future<void> toggle() async {
    code = isAr ? 'en' : 'ar';
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString('lang', code);
    } catch (_) {}
  }
}

const Map<String, List<String>> _s = {
  // [عربي, English]
  'app_title': ['مراجع الطلبات', 'Order Checker'],
  'brand_a': ['مراجع', 'Order'],
  'brand_b': ['الطلبات', 'Checker'],
  'lang_toggle': ['English', 'العربية'],
  'language': ['اللغة', 'Language'],
  'dark_mode': ['الوضع الداكن', 'Dark mode'],
  'dark_mode_hint': [
    'مظهر مريح للعمل في إضاءة المخزن',
    'Comfortable display for warehouse lighting',
  ],
  'cancel': ['إلغاء', 'Cancel'],
  'save': ['حفظ', 'Save'],
  'close': ['إغلاق', 'Close'],
  'refresh': ['تحديث', 'Refresh'],
  'logout': ['تسجيل الخروج', 'Sign out'],
  'users': ['المستخدمون', 'Users'],
  'copied': ['تم النسخ', 'Copied'],

  // الدخول
  'pin_label': ['الرقم السري', 'PIN'],
  'login_btn': ['تسجيل الدخول', 'Sign in'],
  'err_pin': ['الرقم السري غير صحيح', 'Incorrect PIN'],
  'err_rate_limit': [
    'تم تجاوز عدد المحاولات. انتظر 15 دقيقة وحاول مرة أخرى',
    'Too many failed attempts. Wait 15 minutes and try again',
  ],
  'err_session_expired': [
    'انتهت صلاحية الجلسة، سجّل الدخول مرة أخرى',
    'Session expired, please sign in again',
  ],
  'err_conn': [
    'تعذّر الاتصال، حاول مرة أخرى',
    'Connection failed, please try again',
  ],

  // قائمة الطلبات
  'welcome': ['مرحبًا {name}', 'Welcome, {name}'],
  'orders_nav': ['الطلبات', 'Orders'],
  'status_online': ['متصل', 'Online'],
  'status_offline': ['غير متصل', 'Offline'],
  'status_queue': ['طابور Offline: {n}', 'Offline queue: {n}'],
  'status_lock_active': ['القفل نشط', 'Lock active'],
  'status_lock_unverified': ['تعذر التحقق من القفل', 'Lock not verified'],
  'orders_search': [
    'ابحث برقم الطلب أو اسم الفرع',
    'Search by order number or branch',
  ],
  'f_open': ['غير المكتملة', 'Open'],
  'f_all_orders': ['الكل', 'All'],
  'orders_err': [
    'تعذّر تحميل الطلبات. تحقّق من الاتصال.',
    'Could not load orders. Check your connection.',
  ],
  'no_orders': ['لا توجد طلبات.', 'No orders.'],
  'load_more': ['تحميل المزيد', 'Load more'],
  'retry': ['إعادة المحاولة', 'Retry'],
  'branch_unknown': ['فرع غير محدد', 'Unknown branch'],
  'lines_total': ['{n} سطر', '{n} lines'],
  'reviewed_n': ['تمت مراجعة {n}', '{n} reviewed'],
  'left_n': ['المتبقي {n}', '{n} left'],
  'short_badge': ['نواقص {n}', '{n} short'],
  'approved_by': ['معتمد: {name}', 'Approved: {name}'],
  'in_review_by': ['قيد المراجعة: {name}', 'In review: {name}'],
  'yours': ['أنت تراجعه', 'Yours'],
  'order_locked': [
    'هذا الطلب قيد المراجعة بواسطة {name}',
    'This order is being reviewed by {name}',
  ],
  'approve_order': ['اعتماد الطلب', 'Approve order'],
  'approve_order_confirm': [
    'سيتم اعتماد الطلب نهائيًا وإغلاق البالتات. لن تُقبل تحديثات الالتقاط بعد ذلك. هل تريد المتابعة؟',
    'This permanently approves the order and closes its pallets. Pick updates will be blocked afterward. Continue?',
  ],
  'approved_success': ['تم اعتماد الطلب', 'Order approved'],
  'approve_locked': [
    'لا يمكن اعتماد الطلب لأنه مفتوح لدى مراجع آخر',
    'Cannot approve while another checker has the order open',
  ],
  'approve_incomplete': [
    'لا يمكن اعتماد طلب غير مكتمل',
    'An incomplete order cannot be approved',
  ],
  'approved_already': [
    'تم اعتماد هذا الطلب بالفعل',
    'This order is already approved',
  ],
  'open_err': ['تعذّر فتح الطلب', 'Could not open the order'],
  'unlock': ['فك القفل', 'Unlock'],
  'unlocked': ['تم فك القفل', 'Unlocked'],

  // الكارت
  'pallet': ['البالتة', 'Pallet'],
  'sku': ['SKU', 'SKU'],
  'barcode_label': ['باركود', 'Barcode'],
  'image_unavailable': ['تعذّر تحميل الصورة', 'Image could not be loaded'],
  'qty_label': ['الكمية', 'Quantity'],
  'quantity_calculator': ['إدخال الكمية', 'Enter quantity'],
  'qty_increase': ['زيادة الكمية', 'Increase quantity'],
  'qty_decrease': ['تقليل الكمية', 'Decrease quantity'],
  'qty_clear': ['مسح الكمية', 'Clear quantity'],
  'qty_delete': ['حذف آخر رقم', 'Delete last digit'],
  'qty_limit': [
    'الحد الأقصى للكمية 1,000,000',
    'Maximum quantity is 1,000,000',
  ],
  'confirm_qty': ['تأكيد الكمية', 'Confirm quantity'],
  'counted_earlier': ['تم عدّ {n} سابقًا', '{n} counted earlier'],
  'nf_chip': ['غير موجود: {n}', 'NOT FOUND: {n}'],
  'dmg_chip': ['تالف: {n}', 'DAMAGE: {n}'],
  'already_done': ['اكتملت مراجعة هذا الصنف', 'This item is fully reviewed'],
  'prev': ['السابق', 'Previous'],
  'next': ['التالي', 'Next'],
  'lookup': ['بحث', 'LOOK UP'],
  'new_pallet': ['بالتة جديدة', 'New pallet'],
  'new_pallet_confirm': [
    'سيتم إغلاق البالتة الحالية وفتح بالتة جديدة. هل تريد المتابعة؟',
    'The current pallet will close and a new one will open. Continue?',
  ],
  'reopen_last_pallet': ['إعادة فتح آخر بالتة', 'Reopen last pallet'],
  'pallet_reopened': ['تمت إعادة فتح البالتة {p}', 'Pallet {p} reopened'],
  'pallet_reopen_expired': [
    'انتهت مهلة 5 دقائق لإعادة فتح البالتة',
    'The 5-minute pallet reopen window has expired',
  ],
  'pallet_reopen_not_empty': [
    'لا يمكن إعادة الفتح؛ البالتة الحالية تحتوي على حركات',
    'Cannot reopen while the current pallet contains activity',
  ],
  'pallet_reopen_none': [
    'لا توجد بالتة مغلقة لإعادة فتحها',
    'No closed pallet to reopen',
  ],
  'pallet_contents_empty': ['محتويات البالتة: فارغة', 'Pallet contents: empty'],
  'pallet_summary_unavailable': [
    'تعذّر تحديث ملخص البالتة',
    'Pallet summary unavailable',
  ],
  'scan_plus_one': ['كل مسحة تضيف +1', '+1 per scan'],
  'undo': ['تراجع / أعد العد', 'Undo / Re-count'],
  'undo_short': ['تراجع', 'Undo'],
  'undo_none': [
    'لا توجد حركة عدّ قابلة للتراجع لهذا الصنف',
    'No count to undo for this item',
  ],
  'undo_done': [
    'تم عكس آخر حركة؛ أعد العدّ الآن',
    'Last count reversed; recount now',
  ],
  'over_pick_title': ['تسجيل زيادة سحب', 'Record over-pick'],
  'over_pick_confirm': [
    'هل تريد تسجيل {n} وحدة كزيادة سحب لهذا الصنف؟',
    'Record {n} units as an over-pick for this item?',
  ],
  'record_incident': ['تسجيل الحالة', 'Record incident'],
  'over_pick_logged': ['تم تسجيل زيادة سحب: {n}', 'Over-pick recorded: {n}'],
  'mis_pick_logged': [
    'تم تسجيل الباركود {c} كصنف بالخطأ',
    'Barcode {c} recorded as a mis-pick',
  ],
  'scan_incident_error': [
    'تعذّر تسجيل حركة المسح؛ تحقق من الاتصال والقفل',
    'Could not record scan incident; check connection and order lock',
  ],
  'pallet_empty': [
    'لا يمكن فتح بالتة جديدة قبل إضافة عدّ إلى الحالية',
    'Add at least one count to the current pallet first',
  ],
  'pallet_opened': ['تم فتح البالتة {p}', 'Pallet {p} opened'],
  'pallets': ['البالتات', 'Pallets'],
  'saved': ['تم تسجيل الكمية', 'Quantity saved'],
  'saved_clear_nf': [
    'تم تسجيل الكمية، وتم مسح {n} من غير موجود',
    'Saved, and {n} cleared from NOT FOUND',
  ],
  'saved_short': ['تم تسجيل الكمية والنواقص', 'Saved with shortages'],
  'recount_prompt': [
    'الكمية لا تطابق المتوقع — أعد العدّ وأدخل الكمية مرة أخرى',
    'Count does not match expected — recount and re-enter the quantity',
  ],
  'over_alert': [
    'الكمية أكبر من المتاح. لم يتم التسجيل',
    'Quantity exceeds what is available. Not saved',
  ],
  'enter_qty': ['أدخل الكمية', 'Enter a quantity'],
  'all_done': ['اكتملت مراجعة جميع الأصناف', 'All items are reviewed'],
  'lock_lost': [
    'فقدت قفل هذا الطلب لأن مراجعًا آخر فتحه',
    'You lost the lock on this order',
  ],
  'heartbeat_offline': [
    'Offline — تعذّر التحقق من قفل الطلب. يمكنك مواصلة العدّ؛ ستتم إعادة المحاولة.',
    'Offline — Could not verify the order lock. You can continue counting; verification will retry.',
  ],
  'heartbeat_unverified': [
    'تعذّر التحقق من قفل الطلب. يمكنك مواصلة العدّ، وسيُعاد التحقق.',
    'Could not verify the order lock. You can continue counting; verification will retry.',
  ],
  'save_err': [
    'تعذّر الحفظ. تحقّق من الاتصال وأعد المحاولة',
    'Could not save. Check your connection and retry',
  ],
  'scan_field': ['امسح الباركود', 'Scan barcode'],
  'scan_prompt': ['امسح باركود الصنف', 'Scan the item barcode'],
  'code_not_in_order': [
    'الباركود {c} غير موجود في هذا الطلب',
    'Barcode {c} is not in this order',
  ],
  'camera_scan': ['المسح بالكاميرا', 'Scan with camera'],
  'camera_title': ['مسح الباركود', 'Scan barcode'],

  // نافذة الناقص
  'shortage_title': ['يوجد نقص في الكمية', 'There is a quantity shortage'],
  'shortage_damage_hint': [
    'أدخل الكمية التالفة التي تراها فعليًا فقط. الكمية غير الموجودة تُسجل تلقائيًا.',
    'Enter only the damaged quantity you actually see. Missing quantity is recorded automatically.',
  ],
  'shortage_info': [
    'المتوقع {e}  |  المعدود {c}  |  الناقص {g}',
    'Expected {e}  |  Counted {c}  |  Missing {g}',
  ],
  'not_found': ['غير موجود', 'NOT FOUND'],
  'damage': ['تالف', 'DAMAGE'],
  'all_btn': ['الكل', 'All'],
  'unclassified': ['بدون تصنيف: {n}', 'Unclassified: {n}'],
  'confirm': ['تأكيد', 'Confirm'],
  'back_edit': ['رجوع للتعديل', 'Back to edit'],

  // Look up
  'lookup_title': ['الأصناف', 'Items'],
  'lookup_search': [
    'ابحث بالوصف أو SKU أو الباركود',
    'Search by description, SKU or barcode',
  ],
  'lk_all': ['الكل', 'All'],
  'lk_pending': ['لم تتم مراجعتها', 'Not reviewed'],
  'st_counted': ['تم العد', 'Counted'],
  'st_pending': ['لم تتم', 'Pending'],

  // التقرير
  'report': ['التقرير', 'Report'],
  'copy_report': ['نسخ التقرير', 'Copy report'],
  'rep_title': [
    'تقرير مراجعة {order} — {store}',
    'Review report {order} — {store}',
  ],
  'rep_summary': [
    'تمت مراجعة {r} من {t} صنف | بنواقص: {s}',
    'Reviewed {r} of {t} items | With shortages: {s}',
  ],
  'rep_short_line': [
    '- {item} | {desc} | معدود {c} | غير موجود {nf} | تالف {d}',
    '- {item} | {desc} | counted {c} | NOT FOUND {nf} | DAMAGE {d}',
  ],
  'rep_pending': ['لم تتم مراجعة {n} صنف', '{n} items not reviewed yet'],
  'rep_pallets': ['البالتات:', 'Pallets:'],
  'rep_pallet_line': [
    '- {p} | {u} وحدة | {l} سطر | {st}',
    '- {p} | {u} units | {l} lines | {st}',
  ],
  'slip_title': ['إذن النواقص والتالف', 'Shortage and damage slip'],
  'slip_requires_approval': [
    'يمكن طباعة إذن النواقص بعد اعتماد الطلب',
    'The shortage slip is available after order approval',
  ],
  'report_unavailable': ['تعذر تحميل التقرير', 'Could not load the report'],
  'slip_order': ['الطلب: {order}', 'Order: {order}'],
  'slip_store': ['الفرع: {store}', 'Store: {store}'],
  'slip_location': ['الموقع', 'Location'],
  'slip_item': ['الصنف', 'Item'],
  'slip_description': ['الوصف', 'Description'],
  'slip_barcode': ['الباركود', 'Barcode'],
  'slip_shortage': ['نقص', 'Shortage'],
  'slip_damage': ['تالف', 'Damaged'],
  'slip_not_found': ['غير موجود', 'Not found'],
  'damage_qty_reason': ['تالف ({n})', 'Damage ({n})'],
  'not_found_qty_reason': ['غير موجود ({n})', 'Not found ({n})'],
  'shortage_qty_reason': ['نقص ({n})', 'Shortage ({n})'],
  'rep_line': ['السطر', 'Line'],
  'rep_requested': ['المطلوب', 'Requested'],
  'rep_picked': ['المجهز', 'Picked'],
  'rep_packed': ['المعدود', 'Packed'],
  'rep_reviewed': ['تمت المراجعة', 'Reviewed'],
  'rep_status': ['الحالة', 'Status'],
  'pallet_status': ['الحالة', 'Status'],
  'pallet_units': ['الوحدات', 'Units'],
  'pallet_line_count': ['عدد السطور', 'Line count'],
  'pallet_created_at': ['وقت الإنشاء', 'Created'],
  'pallet_closed_at': ['وقت الإغلاق', 'Closed'],
  'pick_open': ['مفتوح', 'Open'],
  'pick_closed': ['مغلق', 'Closed'],
  'pallet_totals': ['إجمالي البالتات', 'Pallet totals'],
  'pallet_details': ['تفاصيل البالتات', 'Pallet details'],
  'slip_total': ['إجمالي الوحدات: {n}', 'Total units: {n}'],
  'slip_supervisor_sign': [
    'توقيع المشرف: ____________________',
    'Supervisor signature: ____________________',
  ],
  'slip_loader_sign': [
    'توقيع اللودر: ____________________',
    'Loader signature: ____________________',
  ],
  'print_slip': ['طباعة إذن النواقص', 'Print shortage slip'],
  'pallet_manifest': ['ملصق محتويات البالتة', 'Pallet manifest label'],
  'print_label': ['طباعة الملصق', 'Print label'],
  'damage_reason': ['سبب التلف', 'Damage reason'],
  'damage_reason_hint': [
    'اكتب وصفًا مختصرًا للتلف',
    'Briefly describe the damage',
  ],
  'damage_photo_add': ['إرفاق صورة للتالف', 'Attach damage photo'],
  'damage_photo_selected': ['تم اختيار صورة', 'Photo selected'],
  'damage_photo_invalid': [
    'تعذر قراءة الصورة أو ضغطها',
    'Could not read or compress the image',
  ],
  'damage_photo_too_large': [
    'حجم الصورة بعد الضغط أكبر من الحد المسموح',
    'Compressed image is larger than the allowed limit',
  ],
  'damage_photo_saved': ['تم حفظ العدّ والصورة', 'Count and photo saved'],
  'damage_photo_save_failed': [
    'تم حفظ العدّ لكن تعذر حفظ الصورة؛ أعد المحاولة من تقرير الصور',
    'Count saved, but the photo failed to save; retry from the photo report',
  ],
  'damage_photos': ['صور التلف', 'Damage photos'],
  'damage_photos_empty': [
    'لا توجد صور تلف لهذا الطلب',
    'No damage photos for this order',
  ],
  'damage_photo_by': ['بواسطة {name} في {time}', 'By {name} at {time}'],
  'damage_photo_retry': ['إعادة رفع الصورة', 'Retry photo upload'],
  'damage_reason_required': ['أدخل سبب التلف', 'Enter a damage reason'],
  'damage_report': ['تقرير صور التلف', 'Damage photo report'],
  'reviewer_kpi': ['إنتاجية المراجعين', 'Reviewer productivity'],
  'kpi_title': ['إنتاجية المراجعين', 'Reviewer productivity'],
  'kpi_select_day': ['اختر اليوم', 'Select day'],
  'kpi_shift': ['الوردية', 'Shift'],
  'kpi_lines': ['السطور', 'Lines'],
  'kpi_pieces': ['القطع المعدودة', 'Counted pieces'],
  'kpi_pallets': ['البالتات', 'Pallets'],
  'kpi_minutes': ['مدة النشاط (دقيقة)', 'Active span (minutes)'],
  'kpi_empty': [
    'لا توجد حركات في اليوم المحدد',
    'No activity on the selected day',
  ],
  'shift_1': ['08:00–16:00', '08:00–16:00'],
  'shift_2': ['16:00–00:00', '16:00–00:00'],
  'shift_3': ['00:00–08:00', '00:00–08:00'],
  'shift': ['الوردية', 'Shift'],
  'reviewer': ['المراجع', 'Reviewer'],
  'export_excel': ['تصدير إلى Excel', 'Export to Excel'],
  'print_pdf': ['طباعة / PDF', 'Print / PDF'],
  'filter': ['تصفية', 'Filter'],
  'filter_column': ['تصفية {column}', 'Filter {column}'],
  'filter_values_search': ['ابحث في القيم', 'Search values'],
  'clear_filter': ['مسح التصفية', 'Clear filter'],
  'select_visible': ['تحديد الظاهر', 'Select visible'],
  'blank_value': ['(فارغ)', '(Blank)'],
  'apply': ['تطبيق', 'Apply'],
  'edit_user': ['تعديل المستخدم', 'Edit user'],
  'remove_user': ['إيقاف المستخدم', 'Deactivate user'],
  'deactivate_user_confirm': [
    'هل تريد إيقاف المستخدم {name}؟',
    'Deactivate user {name}?',
  ],
  'sync_now': ['مزامنة الآن ({n})', 'Sync now ({n})'],
  'synced': ['تمت مزامنة {n} عملية', '{n} operations synced'],
  'offline_queued': [
    'لا يوجد اتصال — تم الحفظ محلياً وسيتم الإرسال عند عودة الشبكة',
    'Offline — saved locally, will send when connection returns',
  ],
  'offline_failed_count': [
    'عمليات Offline فشلت نهائياً ({n})',
    'Offline operations failed permanently ({n})',
  ],
  'offline_failed_title': [
    'عمليات Offline لم تُقبل',
    'Offline operations rejected',
  ],
  'offline_failed_notice': [
    'رفض السيرفر {n} عملية نهائياً. افتح القائمة لعرض السبب.',
    'The server permanently rejected {n} operation(s). Open the menu to see why.',
  ],

  // المستخدمون
  'users_title': ['إدارة المستخدمين', 'Manage users'],
  'add_user': ['إضافة مستخدم', 'Add user'],
  'name_label': ['الاسم', 'Name'],
  'pin_new': ['الرقم السري (من 4 إلى 8 أرقام)', 'PIN (4 to 8 digits)'],
  'role': ['الصلاحية', 'Role'],
  'role_admin': ['مدير', 'Admin'],
  'role_checker': ['مراجع', 'Checker'],
  'active': ['نشط', 'Active'],
  'inactive': ['موقوف', 'Inactive'],
  'reset_pin': ['تغيير الرقم السري', 'Reset PIN'],
  'new_pin_label': ['الرقم السري الجديد', 'New PIN'],
  'user_created': ['تم إنشاء المستخدم', 'User created'],
  'user_removed': ['تم إيقاف المستخدم', 'User deactivated'],
  'pin_changed': ['تم تغيير الرقم السري', 'PIN changed'],
  'err_name': ['أدخل الاسم', 'Enter a name'],
  'err_pin_format': [
    'الرقم السري يجب أن يتكوّن من 4 إلى 8 أرقام',
    'PIN must be 4 to 8 digits',
  ],
  'err_pin_taken': [
    'هذا الرقم السري مستخدم، اختر رقمًا آخر',
    'This PIN is already in use, choose another',
  ],
  'err_forbidden': [
    'لا تملك صلاحية تنفيذ هذا الإجراء',
    'You do not have permission for this action',
  ],
  'err_self': [
    'لا يمكنك إيقاف حسابك الحالي',
    'You cannot deactivate your own account',
  ],
  'err_migration_v6': [
    'إجراءات إدارة المستخدمين غير جاهزة على قاعدة البيانات. شغّل supabase/migration_v6.sql ثم أعد المحاولة.',
    'User-management functions are missing from the database. Run supabase/migration_v6.sql, then retry.',
  ],
  'err_user_migrations': [
    'إجراءات المستخدمين غير موجودة في قاعدة البيانات. تأكد من تشغيل migration_users.sql وmigration_v6.sql.',
    'User-management functions are missing. Make sure migration_users.sql and migration_v6.sql have been applied.',
  ],
  'err_last_admin': [
    'لا يمكن إيقاف آخر مدير نشط.',
    'The last active admin cannot be deactivated.',
  ],
  'err_self_role': [
    'لا يمكنك تغيير صلاحية حسابك الحالي.',
    'You cannot change your own role.',
  ],
  'err_role_invalid': [
    'الصلاحية المحددة غير صحيحة.',
    'The selected role is invalid.',
  ],
  'err_generic': ['تعذّر تنفيذ العملية', 'The operation failed'],
  'no_users': ['لا يوجد مستخدمون.', 'No users.'],

  // البيانات
  'data': ['البيانات', 'Data'],
  'data_title': ['البيانات والنسخ الاحتياطي', 'Data & backup'],
  'db_status': ['حالة قاعدة البيانات', 'Database status'],
  'db_size': ['{used} من {limit} ميجا', '{used} of {limit} MB'],
  'db_counts': [
    '{o} أوردر | {l} سطر | {b} فرع',
    '{o} orders | {l} lines | {b} branches',
  ],
  'db_oldest': ['أقدم أوردر: {d}', 'Oldest order: {d}'],
  'db_archive_none': [
    'لم تتم أي أرشفة بعد (تتم من الجهاز بالسكريبت)',
    'No archive yet (runs from the PC script)',
  ],
  'db_archive_last': [
    'آخر أرشفة: {d} | نجح {ok} | فشل {bad} | متخطى {skip}',
    'Last archive: {d} | ok {ok} | failed {bad} | skipped {skip}',
  ],
  'db_warn': [
    'المساحة قاربت على الامتلاء، شغّل الأرشفة',
    'Storage is nearly full, run the archive',
  ],
  'upload': ['رفع الشيتات', 'Upload sheets'],
  'up_items': [
    'رفع الأصناف والباركودات والصور',
    'Upload items, barcodes and images',
  ],
  'up_hint_items': [
    'ملف XLSX أو CSV: Item number، Bar code، Description، Image Url',
    'XLSX or CSV: Item number, Bar code, Description, Image Url',
  ],
  'up_requested': [
    'رفع Requested (التصدير الأول)',
    'Upload Requested (first export)',
  ],
  'up_picked': ['رفع Picked (التصدير الثاني)', 'Upload Picked (second export)'],
  'up_branches': ['رفع الفروع (CSV)', 'Upload branches (CSV)'],
  'up_hint_xlsx': ['ملف xlsx من Dynamics', 'xlsx file from Dynamics'],
  'up_hint_csv': [
    'ملف CSV فيه عمودان: ST و Store',
    'CSV with two columns: ST and Store',
  ],
  'preview': ['معاينة قبل الرفع', 'Preview before upload'],
  'pv_file': ['الملف: {f}', 'File: {f}'],
  'pv_rows': ['عدد السطور: {n}', 'Rows: {n}'],
  'pv_orders': ['عدد الأوردرات: {n}', 'Orders: {n}'],
  'pv_units': ['مجموع الكمية: {n}', 'Total quantity: {n}'],
  'pv_status': ['حسب الحالة: {s}', 'By status: {s}'],
  'pv_closed': [
    'سيُسجَّل {n} سطر كمسحوب (Closed)',
    '{n} lines will be marked picked (Closed)',
  ],
  'pv_skipped': [
    'تم تجاهل {n} سطر (تحميل Dock أو بدون صنف)',
    'Skipped {n} lines (Dock loading or no item)',
  ],
  'pv_sample': ['أمثلة: {s}', 'Samples: {s}'],
  'pv_item_count': ['عدد الأصناف: {n}', 'Items: {n}'],
  'pv_barcode_count': ['عدد الباركودات: {n}', 'Barcodes: {n}'],
  'pv_missing_images': ['صفوف بلا صورة: {n}', 'Rows without image: {n}'],
  'pv_invalid_images': [
    'صفوف بصورة غير HTTPS صالحة: {n}',
    'Rows with invalid or non-HTTPS image URL: {n}',
  ],
  'err_item_image_conflict': [
    'الصنف {item} له أكثر من رابط صورة؛ وحّد الرابط قبل الرفع',
    'Item {item} has multiple image URLs; use one URL before upload',
  ],
  'err_barcode_conflict': [
    'يوجد {n} باركود مرتبط بأكثر من SKU: {d}',
    '{n} barcodes are assigned to multiple SKUs: {d}',
  ],
  'barcode_db_conflicts': [
    'هذه الباركودات مرتبطة حالياً بأصناف أخرى ({n}):',
    'These barcodes are currently assigned to other items ({n}):',
  ],
  'barcode_conflict_row': [
    '{barcode}: الصنف الحالي {old} ← الصنف الجديد {new}',
    '{barcode}: current item {old} -> incoming item {new}',
  ],
  'approve_barcode_changes': [
    'أوافق على نقل ملكية الباركودات المعروضة',
    'I approve reassignment of the listed barcodes',
  ],
  'err_barcode_owner_conflict': [
    'تغيّرت ملكية باركود أثناء الرفع. أعد المعاينة قبل المحاولة مجدداً.',
    'A barcode owner changed during upload. Preview the catalog again before retrying.',
  ],
  'confirm_upload': ['تأكيد الرفع', 'Confirm upload'],
  'uploading': ['جارٍ الرفع...', 'Uploading...'],
  'up_done': ['تم رفع {n} سطر', 'Uploaded {n} rows'],
  'up_partial': [
    'تم رفع {n} سطر قبل فشل جزء آخر: {e}. أعد معاينة الملف وحاول مرة أخرى',
    'Uploaded {n} rows before another part failed: {e}. Review the file and retry',
  ],
  'err_file_type': ['اختر ملف xlsx أو csv', 'Choose an xlsx or csv file'],
  'err_file_read': ['تعذّرت قراءة الملف', 'Could not read the file'],
  'err_file_empty': ['الملف فارغ', 'The file is empty'],
  'err_cols': ['أعمدة ناقصة في الملف: {c}', 'Missing columns: {c}'],
  'err_invalid_rows': [
    'يوجد {n} صف بكمية أو بيانات غير صالحة؛ لم يتم الرفع',
    '{n} rows have invalid quantity or data; nothing was uploaded',
  ],
  'err_duplicate_rows': [
    'يوجد صف مكرر لنفس سطر Dynamics؛ لم يتم الرفع',
    'Duplicate Dynamics line rows; nothing was uploaded',
  ],
  'err_requested_exists': [
    'بيانات Requested لهذا السطر موجودة ومختلفة؛ لا يمكن استبدال أساس الطلب',
    'This Requested line already exists with different data; the order baseline cannot be replaced',
  ],
  'err_requested_already_imported': [
    'تم تسجيل Requested لهذا الطلب بالفعل؛ لا يمكن إضافة سطور جديدة إليه',
    'Requested was already imported for this order; new lines cannot be added',
  ],
  'err_requested_incomplete': [
    'إعادة رفع Requested لا تحتوي كل سطور الطلب المحفوظة',
    'The Requested re-upload does not contain every saved order line',
  ],
  'err_requested_order_mismatch': [
    'رقم الطلب لهذا Work ID مختلف عن البيانات المحفوظة',
    'The order number for this Work ID differs from the saved data',
  ],
  'err_picked_without_requested': [
    'يوجد سطر Picked ليس له سطر مقابل في Requested',
    'A Picked line has no matching Requested line',
  ],
  'err_picked_item_mismatch': [
    'الصنف في ملف Picked مختلف عن الصنف المحفوظ في Requested',
    'The item in Picked differs from the saved Requested item',
  ],
  'err_picked_order_mismatch': [
    'رقم الطلب في ملف Picked مختلف عن الرقم المحفوظ لهذا Work ID',
    'Picked has a different order number for this Work ID',
  ],
  'err_picked_incomplete': [
    'ملف Picked لا يحتوي كل سطور هذا Work ID؛ لم يتم تحديثه',
    'The Picked file does not contain every line for this Work ID; it was not updated',
  ],
  'err_picked_below_count': [
    'كمية Picked أقل من كمية تم عدّها أو تصنيفها بالفعل؛ يلزم مراجعة المشرف',
    'Picked quantity is lower than a quantity already counted or classified; supervisor review is required',
  ],
  'err_order_approved': [
    'لا يمكن تحديث الالتقاط بعد اعتماد الطلب',
    'Picked data cannot be updated after order approval',
  ],
  'err_work_archived': [
    'تمت أرشفة هذا Work ID ولا يمكن استيراده مرة أخرى',
    'This Work ID was archived and cannot be imported again',
  ],
  'err_import_bad_rows': [
    'بيانات الاستيراد غير صالحة؛ لم يتم تحديث هذا الطلب',
    'Import data is invalid; this order was not updated',
  ],
  'err_no_rows': ['لا توجد سطور صالحة للرفع', 'No valid rows to upload'],
  'export': ['تصدير نسخة', 'Export a copy'],
  'exp_period': ['الفترة', 'Period'],
  'exp_backup_note': [
    'هذه تقارير CSV وليست نسخة كاملة قابلة للاستعادة',
    'These CSV reports are not a complete restorable backup',
  ],
  'exp_7': ['آخر 7 أيام', 'Last 7 days'],
  'exp_30': ['آخر 30 يوم', 'Last 30 days'],
  'exp_all': ['كل البيانات', 'All data'],
  'exp_lines': ['تصدير تقرير السطور (CSV)', 'Export lines report (CSV)'],
  'exp_log': ['تصدير سجل الخطوات بالأوقات (CSV)', 'Export activity log (CSV)'],
  'exp_done': ['تم تصدير {n} صف', 'Exported {n} rows'],
  'exp_empty': ['لا توجد بيانات في هذه الفترة', 'No data in this period'],
  'exp_cancel': ['تم الإلغاء', 'Cancelled'],
};

/// زر تبديل اللغة (عربي / English). light=true فوق الهيدر البرتقالي (نص كريمي)، وfalse فوق الخلفية الكريمية (نص عنابي).
class LangButton extends StatelessWidget {
  const LangButton({super.key, this.light = true});
  final bool light;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: Lang.i.toggle,
    child: Text(
      tr('lang_toggle'),
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: light ? const Color(0xFFF4EDE3) : const Color(0xFF411517),
      ),
    ),
  );
}

/// ترجمة نص بالمفتاح، مع استبدال {name} بالقيم.
String tr(String key, [Map<String, Object?> args = const {}]) {
  final v = _s[key];
  var out = v == null ? key : v[Lang.i.isAr ? 0 : 1];
  args.forEach((k, val) => out = out.replaceAll('{$k}', '$val'));
  return out;
}
