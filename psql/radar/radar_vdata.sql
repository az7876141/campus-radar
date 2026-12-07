\encoding UTF8
SET search_path TO radar_eer, public;

-- 1. 建立分類樹輔助函式 (參數加上 p_ 前綴避免欄位名稱衝突)
DROP FUNCTION IF EXISTS radar_eer.insertClass(integer, varchar, varchar) CASCADE;

CREATE FUNCTION radar_eer.insertClass(p_pcid integer, p_pname varchar, p_cname varchar)
RETURNS integer
LANGUAGE plpgsql
AS $$
DECLARE
    v_ccid integer;
    parent_idpath varchar(100);
BEGIN
    IF NOT EXISTS (SELECT 1 FROM radar_eer.class WHERE cid = p_pcid) THEN
        RAISE EXCEPTION 'Parent class with cid % does not exist', p_pcid;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM radar_eer.class WHERE cid = p_pcid AND name = p_pname) THEN
        RAISE EXCEPTION 'Class with cid %, name % does not exist', p_pcid, p_pname;
    END IF;

    SELECT c.cid INTO v_ccid
    FROM radar_eer.inheritance AS i, radar_eer.class AS c
    WHERE i.pcid = p_pcid
      AND c.cid = i.ccid
      AND c.name = p_cname
    ORDER BY c.cid LIMIT 1;

    IF v_ccid IS NULL THEN
        INSERT INTO radar_eer.class (name) VALUES (p_cname) RETURNING cid INTO v_ccid;
    END IF;

    INSERT INTO radar_eer.inheritance (pcid, ccid)
    VALUES (p_pcid, v_ccid)
    ON CONFLICT (pcid, ccid) DO NOTHING;

    SELECT idpath INTO parent_idpath FROM radar_eer.class WHERE cid = p_pcid;

    UPDATE radar_eer.class
    SET namepath = concat_ws('/', NULLIF(p_pname, ''), p_cname),
        idpath = concat_ws('/', NULLIF(parent_idpath, ''), v_ccid::varchar)
    WHERE cid = v_ccid;

    RETURN v_ccid;
END;
$$;

-- 2. 建立五大校園二手分類目錄
SELECT radar_eer.insertClass(0, '全部分類', '書籍教材');
SELECT radar_eer.insertClass(0, '全部分類', '機車交通');
SELECT radar_eer.insertClass(0, '全部分類', '3C電子');
SELECT radar_eer.insertClass(0, '全部分類', '生活家電');
SELECT radar_eer.insertClass(0, '全部分類', '家具寢具');

-- 3. 寫入資料來源平台 (Source) 與測試學生帳號 (User)
DO $$
DECLARE
    v_src_dcard_ncnu integer;
    v_src_dcard_2nd integer;
    v_src_fb_ncnu integer;
    v_user_roy integer;
    v_post_oid integer;
    v_item_oid integer;
    v_cid_book integer;
    v_cid_moto integer;
    v_cid_3c integer;
    v_cid_home integer;
    v_cid_furn integer;
BEGIN
    -- 取得各分類 cid
    SELECT cid INTO v_cid_book FROM radar_eer.class WHERE name = '書籍教材' LIMIT 1;
    SELECT cid INTO v_cid_moto FROM radar_eer.class WHERE name = '機車交通' LIMIT 1;
    SELECT cid INTO v_cid_3c   FROM radar_eer.class WHERE name = '3C電子' LIMIT 1;
    SELECT cid INTO v_cid_home FROM radar_eer.class WHERE name = '生活家電' LIMIT 1;
    SELECT cid INTO v_cid_furn FROM radar_eer.class WHERE name = '家具寢具' LIMIT 1;

    -- 新增來源平台 (Object -> Source)
    INSERT INTO radar_eer.object (title) VALUES ('Dcard 暨大校版') RETURNING oid INTO v_src_dcard_ncnu;
    INSERT INTO radar_eer.source (oid, platform_name, base_url)
    VALUES (v_src_dcard_ncnu, 'Dcard 校版', 'https://www.dcard.tw/f/ncnu');

    INSERT INTO radar_eer.object (title) VALUES ('Dcard 二手交易板') RETURNING oid INTO v_src_dcard_2nd;
    INSERT INTO radar_eer.source (oid, platform_name, base_url)
    VALUES (v_src_dcard_2nd, 'Dcard 二手板', 'https://www.dcard.tw/f/secondhand');

    INSERT INTO radar_eer.object (title) VALUES ('FB 暨大二手拍賣社團') RETURNING oid INTO v_src_fb_ncnu;
    INSERT INTO radar_eer.source (oid, platform_name, base_url)
    VALUES (v_src_fb_ncnu, 'FB 社團', 'https://www.facebook.com/groups/ncnu.market');

    -- 新增測試學生會員 (Object -> User)
    INSERT INTO radar_eer.object (title) VALUES ('測試學生 Roy') RETURNING oid INTO v_user_roy;
    INSERT INTO radar_eer."user" (oid, student_id, email)
    VALUES (v_user_roy, 's115321520', 's115321520@mail1.ncnu.edu.tw');

    -- ==========================================
    -- 寫入模擬貼文 (Post) 與商品 (Item) 與關聯
    -- ==========================================

    -- 商品 1：微積分課本 (書籍教材 / Dcard 校版)
    INSERT INTO radar_eer.object (title) VALUES ('[售] 資工系大一微積分原文書 Stewart 9e') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.dcard.tw/f/ncnu/p/250001', '書況八成新，有少量鉛筆筆記，管院或圖書館面交 $450', NOW() - INTERVAL '2 hours');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_dcard_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('微積分原文書 Stewart 9e') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 450, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_book, v_item_oid);
    -- 模擬學生收藏並設定降價目標 400 元
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type, target_price) VALUES (v_user_roy, v_item_oid, 'favorite', 400);

    -- 商品 2：微積分課本另一賣家 (方便測試同商品比價！)
    INSERT INTO radar_eer.object (title) VALUES ('售微積分課本 9版 幾乎全新') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.facebook.com/groups/ncnu.market/posts/1001', '買來幾乎沒翻過，550元 埔里鎮上或校內可面交', NOW() - INTERVAL '1 day');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_fb_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('微積分原文書 Stewart 9e (近全新)') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 550, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_book, v_item_oid);

    -- 商品 3：二手機車 (機車交通 / FB 社團)
    INSERT INTO radar_eer.object (title) VALUES ('畢業出清！2021 KYMCO GP125 碟煞版') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.facebook.com/groups/ncnu.market/posts/1002', '代步神車，剛換機油與後輪胎，無待修，售 26000 誠可小議', NOW() - INTERVAL '5 hours');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_fb_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('KYMCO GP125 碟煞二手機車') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 26000, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_moto, v_item_oid);

    -- 商品 4：安全帽 (機車交通 / Dcard 校版)
    INSERT INTO radar_eer.object (title) VALUES ('[賣] ZEUS 瑞獅 3/4罩安全帽 附電鍍片') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.dcard.tw/f/ncnu/p/250002', '內襯剛洗過很乾淨，下山騎車必備，售 600 元', NOW() - INTERVAL '12 hours');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_dcard_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('ZEUS 瑞獅 3/4罩安全帽') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 600, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_moto, v_item_oid);

    -- 商品 5：外接螢幕 (3C電子 / Dcard 二手板)
    INSERT INTO radar_eer.object (title) VALUES ('[售] ASUS 24吋 IPS 護眼螢幕 (寫程式神助手)') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.dcard.tw/f/secondhand/p/250003', '宿舍雙螢幕神器，功能完全正常無亮點，附 HDMI 線，售 1800', NOW() - INTERVAL '1 day');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_dcard_2nd, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('ASUS 24吋 IPS 護眼外接螢幕') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 1800, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_3c, v_item_oid);

    -- 商品 6：除濕機 (生活家電 / Dcard 校版)
    INSERT INTO radar_eer.object (title) VALUES ('埔里防潮必備！Panasonic 6公升除濕機') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.dcard.tw/f/ncnu/p/250004', '埔里冬天太潮濕了，搬家帶不走便宜賣 NT$2500，男宿女宿皆可送', NOW() - INTERVAL '3 days');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_dcard_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('Panasonic 國際牌 6L 除濕機') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 2500, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_home, v_item_oid);

    -- 商品 7：宿舍檯燈 (生活家電 / Dcard 校版)
    INSERT INTO radar_eer.object (title) VALUES ('[賣] 小米米家 LED 智慧檯燈 1S') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.dcard.tw/f/ncnu/p/250005', '可調色溫亮度，盒裝完整，售 350 元', NOW() - INTERVAL '4 hours');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_dcard_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('小米米家 LED 智慧檯燈 1S') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 350, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_home, v_item_oid);

    -- 商品 8：人體工學椅 (家具寢具 / FB 社團)
    INSERT INTO radar_eer.object (title) VALUES ('[出售] 網布透氣電腦椅/人體工學椅') RETURNING oid INTO v_post_oid;
    INSERT INTO radar_eer.post (oid, post_url, raw_content, post_time)
    VALUES (v_post_oid, 'https://www.facebook.com/groups/ncnu.market/posts/1003', '坐起來很舒服不會悶熱，昇降正常，售 900 需自取', NOW() - INTERVAL '2 days');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_src_fb_ncnu, v_post_oid, 'publishes');

    INSERT INTO radar_eer.object (title) VALUES ('網布透氣電腦椅 / 人體工學椅') RETURNING oid INTO v_item_oid;
    INSERT INTO radar_eer.item (oid, price, status) VALUES (v_item_oid, 900, 'active');
    INSERT INTO radar_eer.orel (oid1, oid2, rel_type) VALUES (v_post_oid, v_item_oid, 'contains');
    INSERT INTO radar_eer.co (cid, oid) VALUES (v_cid_furn, v_item_oid);

END $$;