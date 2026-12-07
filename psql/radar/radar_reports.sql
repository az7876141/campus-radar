\encoding UTF8

-- 1. 補充第二位測試學生帳號 (方便 Demo 多人社群聯防自動下架機制)
DO $$
DECLARE
    v_user2_oid integer;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM radar_eer."user" WHERE student_id = 's115321521') THEN
        INSERT INTO radar_eer.object (title) VALUES ('測試學生 小明') RETURNING oid INTO v_user2_oid;
        INSERT INTO radar_eer."user" (oid, student_id, email)
        VALUES (v_user2_oid, 's115321521', 's115321521@mail1.ncnu.edu.tw');
    END IF;
END $$;

-- 2. 建立社群檢舉與回報紀錄視圖 (public.radar_reports)
DROP VIEW IF EXISTS public.radar_reports CASCADE;

CREATE VIEW public.radar_reports AS
SELECT
    u.student_id AS reporter_student_id,
    item.item_oid,
    item.item_title,
    item.status AS current_item_status,
    rel.reason,
    rel.since AS reported_at
FROM radar_eer."user" u
JOIN radar_eer.orel rel ON u.oid = rel.oid1 AND rel.rel_type = 'report'
JOIN public.radar_itemlist item ON rel.oid2 = item.item_oid;

-- 3. 落實欄位級別最小權限：dev_user 只能讀取 item 並僅能更新 status 欄位
GRANT SELECT ON TABLE radar_eer.item TO dev_user;
GRANT UPDATE (status) ON TABLE radar_eer.item TO dev_user;
GRANT SELECT ON TABLE public.radar_reports TO dev_user;