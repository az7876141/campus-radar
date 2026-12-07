\encoding UTF8

-- 1. 建立分類目錄視圖 (public.radar_subclass)
-- 顯示父子分類階層，並即時統計各分類底下的商品數量 n
DROP VIEW IF EXISTS public.radar_subclass CASCADE;

CREATE VIEW public.radar_subclass AS
SELECT
    p.cid AS pcid,
    p.name AS pname,
    c.cid AS cid,
    c.name AS name,
    c.namepath AS namepath,
    c.idpath AS idpath,
    COUNT(co.cid) AS n
FROM radar_eer.class p, radar_eer.inheritance i, radar_eer.class c
LEFT JOIN radar_eer.co co ON c.cid = co.cid
WHERE i.ccid = c.cid AND i.pcid = p.cid
GROUP BY p.cid, p.name, c.cid, c.name, c.namepath, c.idpath;

-- 2. 建立商品情報總覽視圖 (public.radar_itemlist)
-- 隱藏 Item <- Object、CO -> Class、ORel -> Post -> Source 等複雜跨表 JOIN
DROP VIEW IF EXISTS public.radar_itemlist CASCADE;

CREATE VIEW public.radar_itemlist AS
SELECT
    i.oid AS item_oid,
    obj_item.title AS item_title,
    i.price,
    i.status,
    c.cid AS class_cid,
    c.name AS class_name,
    p.post_url,
    p.raw_content,
    p.post_time,
    s.platform_name AS source_platform
FROM radar_eer.item i
JOIN radar_eer.object obj_item ON i.oid = obj_item.oid
LEFT JOIN radar_eer.co co ON i.oid = co.oid
LEFT JOIN radar_eer.class c ON co.cid = c.cid
LEFT JOIN radar_eer.orel rel_contains ON i.oid = rel_contains.oid2 AND rel_contains.rel_type = 'contains'
LEFT JOIN radar_eer.post p ON rel_contains.oid1 = p.oid
LEFT JOIN radar_eer.orel rel_publishes ON p.oid = rel_publishes.oid2 AND rel_publishes.rel_type = 'publishes'
LEFT JOIN radar_eer.source s ON rel_publishes.oid1 = s.oid;

-- 3. 落實 API 最小授權原則：只授權讀取 View 給 dev_user
GRANT USAGE ON SCHEMA public TO dev_user;
GRANT SELECT ON TABLE public.radar_subclass TO dev_user;
GRANT SELECT ON TABLE public.radar_itemlist TO dev_user;