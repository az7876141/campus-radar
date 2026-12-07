\encoding UTF8

-- 1. 建立會員收藏與降價追蹤視圖 (public.radar_favorites)
-- 自動比對目前商品價格 (price) 是否已低於或等於學生設定的目標價 (target_price)
DROP VIEW IF EXISTS public.radar_favorites CASCADE;

CREATE VIEW public.radar_favorites AS
SELECT
    u.oid AS user_oid,
    u.student_id,
    item.item_oid,
    item.item_title,
    item.price AS current_price,
    rel.target_price,
    CASE
        WHEN rel.target_price IS NOT NULL AND item.price <= rel.target_price THEN true
        ELSE false
    END AS is_price_dropped,
    item.class_name,
    item.source_platform,
    item.post_url,
    rel.since AS favorited_at
FROM radar_eer."user" u
JOIN radar_eer.orel rel ON u.oid = rel.oid1 AND rel.rel_type = 'favorite'
JOIN public.radar_itemlist item ON rel.oid2 = item.item_oid;

-- 2. 精準授權給 API 專用帳號 dev_user
GRANT USAGE ON SCHEMA radar_eer TO dev_user;
GRANT SELECT ON TABLE radar_eer."user" TO dev_user;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE radar_eer.orel TO dev_user;
GRANT SELECT ON TABLE public.radar_favorites TO dev_user;