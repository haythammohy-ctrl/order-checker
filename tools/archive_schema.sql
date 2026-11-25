-- جداول الأرشيف في SQL Server (قاعدة QC). شغّله من SSMS قبل أول أرشفة (آمن لو اتشغّل أكتر من مرة).
-- ما بيلمسش الجدول الموجود dbo.Sheet1$.
-- النسخة 2: بالتات، عدّ على مرات، NOT FOUND / DAMAGE، وسجل الأحداث بالأوقات (كلها UTC).
USE QC;
GO

IF OBJECT_ID('dbo.archive_works') IS NULL
CREATE TABLE dbo.archive_works (
    work_id        nvarchar(64)  NOT NULL PRIMARY KEY,
    order_no       nvarchar(64)  NOT NULL,
    store_name     nvarchar(256) NULL,
    created_at     datetime2     NOT NULL,
    qc_approved_by int           NULL,
    qc_approved_at datetime2     NULL,
    archived_at    datetime2     NOT NULL DEFAULT SYSUTCDATETIME()
);
IF COL_LENGTH('dbo.archive_works', 'store_name') IS NULL
    ALTER TABLE dbo.archive_works ADD store_name nvarchar(256) NULL;
IF COL_LENGTH('dbo.archive_works', 'qc_approved_by') IS NULL
    ALTER TABLE dbo.archive_works ADD qc_approved_by int NULL;
IF COL_LENGTH('dbo.archive_works', 'qc_approved_at') IS NULL
    ALTER TABLE dbo.archive_works ADD qc_approved_at datetime2 NULL;

IF OBJECT_ID('dbo.archive_lines') IS NULL
CREATE TABLE dbo.archive_lines (
    work_id        nvarchar(64)  NOT NULL,
    line_no        int           NOT NULL,
    item           nvarchar(64)  NOT NULL,
    location       nvarchar(64)  NOT NULL,
    requested_qty  decimal(18,3) NOT NULL,
    pick_status    nvarchar(32)  NOT NULL,
    picked_qty     decimal(18,3) NULL,
    packed_qty     decimal(18,3) NULL,
    packed_by      int           NULL,
    packed_at      datetime2     NULL,
    CONSTRAINT PK_archive_lines PRIMARY KEY (work_id, line_no)
);
IF COL_LENGTH('dbo.archive_lines', 'damage_qty') IS NULL
    ALTER TABLE dbo.archive_lines ADD damage_qty decimal(18,3) NOT NULL DEFAULT 0;
IF COL_LENGTH('dbo.archive_lines', 'nf_qty') IS NULL
    ALTER TABLE dbo.archive_lines ADD nf_qty decimal(18,3) NOT NULL DEFAULT 0;

IF OBJECT_ID('dbo.archive_pallets') IS NULL
CREATE TABLE dbo.archive_pallets (
    pallet_no  nvarchar(80) NOT NULL PRIMARY KEY,
    work_id    nvarchar(64) NOT NULL,
    seq        int          NOT NULL,
    status     nvarchar(16) NOT NULL,
    created_by int          NOT NULL,
    created_at datetime2    NOT NULL,
    closed_by  int          NULL,
    closed_at  datetime2    NULL
);

IF OBJECT_ID('dbo.archive_line_counts') IS NULL
CREATE TABLE dbo.archive_line_counts (
    id         bigint        NOT NULL PRIMARY KEY,
    work_id    nvarchar(64)  NOT NULL,
    line_no    int           NOT NULL,
    pallet_no  nvarchar(80)  NOT NULL,
    qty        decimal(18,3) NOT NULL,
    checker_id int           NOT NULL,
    client_ts  datetime2     NULL,
    created_at datetime2     NOT NULL,
    is_reversal bit          NOT NULL DEFAULT 0
);
IF COL_LENGTH('dbo.archive_line_counts', 'is_reversal') IS NULL
    ALTER TABLE dbo.archive_line_counts ADD is_reversal bit NOT NULL DEFAULT 0;

IF OBJECT_ID('dbo.archive_line_exceptions') IS NULL
CREATE TABLE dbo.archive_line_exceptions (
    id         bigint        NOT NULL PRIMARY KEY,
    work_id    nvarchar(64)  NOT NULL,
    line_no    int           NOT NULL,
    reason     nvarchar(16)  NOT NULL,        -- not_found | damage
    delta      decimal(18,3) NOT NULL,        -- + تسجيل، - مسح (لما الكمية اتلاقت)
    checker_id int           NOT NULL,
    pallet_no  nvarchar(80)  NULL,
    client_ts  datetime2     NULL,
    created_at datetime2     NOT NULL,
    is_reversal bit          NOT NULL DEFAULT 0
);
IF COL_LENGTH('dbo.archive_line_exceptions', 'is_reversal') IS NULL
    ALTER TABLE dbo.archive_line_exceptions ADD is_reversal bit NOT NULL DEFAULT 0;

IF OBJECT_ID('dbo.archive_scan_incidents') IS NULL
CREATE TABLE dbo.archive_scan_incidents (
    id         bigint        NOT NULL PRIMARY KEY,
    work_id    nvarchar(64)  NOT NULL,
    pallet_no  nvarchar(80)  NOT NULL,
    checker_id int           NOT NULL,
    incident   nvarchar(32)  NOT NULL,
    item       nvarchar(64)  NULL,
    barcode    nvarchar(256) NOT NULL,
    qty        decimal(18,3) NOT NULL,
    created_at datetime2     NOT NULL
);

IF OBJECT_ID('dbo.archive_damage_photos') IS NULL
CREATE TABLE dbo.archive_damage_photos (
    id           bigint        NOT NULL PRIMARY KEY,
    work_id      nvarchar(64)  NOT NULL,
    line_no      int           NOT NULL,
    pallet_no    nvarchar(80)  NOT NULL,
    checker_id   int           NOT NULL,
    reason       nvarchar(500) NOT NULL,
    photo_data   varbinary(max) NULL,
    content_type nvarchar(64)  NOT NULL,
    created_at   datetime2     NOT NULL
);

IF OBJECT_ID('dbo.archive_order_events') IS NULL
CREATE TABLE dbo.archive_order_events (
    id         bigint        NOT NULL PRIMARY KEY,
    work_id    nvarchar(64)  NOT NULL,
    pallet_no  nvarchar(80)  NULL,
    checker_id int           NULL,
    event      nvarchar(64)  NOT NULL,
    detail     nvarchar(max) NULL,
    created_at datetime2     NOT NULL
);

IF OBJECT_ID('dbo.archive_checkers') IS NULL
CREATE TABLE dbo.archive_checkers (
    id    int           NOT NULL PRIMARY KEY,
    name  nvarchar(128) NOT NULL
);
GO

-- (الجدول القديم dbo.archive_count_log من النسخة 1 مش بيتستخدم تاني. امسحه لو فاضي: DROP TABLE dbo.archive_count_log)

-- مثال تحليل: الفروق بعد المراجعة، مع الفرع
-- SELECT w.order_no, w.store_name, l.line_no, l.item, l.picked_qty, l.packed_qty, l.damage_qty, l.nf_qty, c.name
-- FROM dbo.archive_lines l
-- JOIN dbo.archive_works w ON w.work_id = l.work_id
-- LEFT JOIN dbo.archive_checkers c ON c.id = l.packed_by
-- WHERE l.damage_qty > 0 OR l.nf_qty > 0;
