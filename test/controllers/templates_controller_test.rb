require "test_helper"
require "zip"

# 無料のひな形(エクセル)のダウンロード(TemplatesController・FreeTemplate の先頭。ROADMAP 2-3)
class TemplatesControllerTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  TEMPLATE = FreeTemplate.find_by_slug("rotation-sheet")

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def download(path = "/templates/rotation-sheet", ip: "203.0.113.9", referer: nil, headers: {})
    headers = { "User-Agent" => BROWSER, "REMOTE_ADDR" => ip }.merge(headers)
    headers["Referer"] = referer if referer
    get path, headers:
  end

  test "ログインなしでダウンロードでき、エクセルの種類と日本語のファイル名で渡す" do
    download
    assert_response :success
    assert_equal FreeTemplate::XLSX_CONTENT_TYPE, response.media_type
    disposition = response.headers["Content-Disposition"]
    assert_match(/\Aattachment; filename="rotepon-rotation-sheet\.xlsx";/, disposition)
    assert_includes disposition, "filename*=UTF-8''#{ERB::Util.url_encode("ローテポン_休憩回しの表のひな形.xlsx")}"
    assert_equal "noindex", response.headers["X-Robots-Tag"]
    assert_equal File.binread(TEMPLATE.file_path), response.body
    # xlsx(zip)の先頭
    assert response.body.start_with?("PK")
  end

  test "ひな形のファイルは3枚のシートと、ローテポンの1行を持つ(作り直したときの確かめ)" do
    sheets = File.binread(TEMPLATE.file_path)
    workbook = Zip::InputStream.open(StringIO.new(sheets)) do |io|
      entries = {}
      while (entry = io.get_next_entry)
        entries[entry.name] = io.read.force_encoding("UTF-8")
      end
      entries
    end
    assert_match(/name="記入例".*name="空の表".*name="かんたん自動"/m, workbook.fetch("xl/workbook.xml"))
    text = workbook.select { |name, _| name.start_with?("xl/") }.values.join
    assert_includes text, "この表を毎朝、出勤した人に合わせて自動で作るのがローテポン"
    assert_includes text, "https://app.rotepon.com/?utm_source=template"
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順 置く 置き場所].each { |word| assert_not_includes text, word, word }
    assert_not_includes workbook.keys.join, "vbaProject", "マクロは入れない"

    # 横の列は記号(A・B・C…)で、表の右に「その日の割り振り」(名前で作ると同じ顔ぶれの日しか使い回せないため)
    example = CGI.unescapeHTML(workbook.fetch("xl/worksheets/sheet1.xml"))
    %w[A B C D].each { |symbol| assert_includes example, "<t>#{symbol} ＝</t>" }
    assert_includes text, "その日の割り振り"
    assert_includes text, "同じ表を何度も使えます"
    blank = CGI.unescapeHTML(workbook.fetch("xl/worksheets/sheet2.xml"))
    %w[A J].each { |symbol| assert_includes blank, "<t>#{symbol} ＝</t>" }

    # かんたん自動の数式(人数の分だけ記号を出す MID・空のマスで 0 を出さない &""・1つずつずらす MOD・
    # 枠を数える COUNTA)と、休憩の色分け
    sheet = CGI.unescapeHTML(workbook.fetch("xl/worksheets/sheet3.xml"))
    assert_includes sheet, 'MID("ABCDEFGHIJKL",COLUMN()-COLUMN($A$14),1)'
    assert_includes sheet, "MOD(COLUMN()-COLUMN($A$14)-1+ROW()-ROW($A$14)-1,COUNTA($B$11:$M$11))+1"
    assert_match(/INDEX\(\$B\$11:\$M\$11,1,MATCH\(.+\)&""\)/, sheet)
    assert_includes sheet, 'LEFT(B15,2)="休憩"'
    assert_includes text, "表が空のときは、Excel の上の黄色い帯の「編集を有効にする」を押してください"
  end

  test "FreeTemplate のどのひな形も、ファイルがある" do
    FreeTemplate.all.each do |template|
      assert File.file?(template.file_path), template.file_path.to_s
      assert_match(/\A[a-z0-9-]+\z/, template.slug)
    end
  end

  test "DailyPageVisit の検証で、ひな形の page(template/<slug>)が通る" do
    FreeTemplate.all.each do |template|
      assert DailyPageVisit.new(date: Date.current, page: template.visit_page, source: "direct", utm_source: "").valid?, template.visit_page
    end
    assert_not DailyPageVisit.new(date: Date.current, page: "template/no-such", source: "direct", utm_source: "").valid?
  end

  test "拡張子付きや、上の階層をたどる道は 404" do
    download "/templates/rotation-sheet.xlsx"
    assert_response :not_found
    download "/templates/..%2Fconfig"
    assert_response :not_found
    download "/templates/..%2F..%2Fconfig%2Fmaster.key"
    assert_response :not_found
    assert_equal 0, DailyPageVisit.count
  end

  test "無いひな形は 404 で、数えない" do
    download "/templates/no-such-template"
    assert_response :not_found
    assert_equal 0, DailyPageVisit.count
  end

  test "ダウンロードを template/<slug> として数える。同じ人は1日1人、記事から押した分も人数に入れる" do
    download referer: "https://app.rotepon.com/guide/break-rotation"
    download referer: "https://app.rotepon.com/guide/break-rotation"
    download ip: "198.51.100.7"

    rows = DailyPageVisit.where(page: "template/rotation-sheet")
    assert_equal [ 2, 3 ], [ rows.sum(:visitors), rows.sum(:views) ]
    assert_equal({ "internal" => 1, "direct" => 1 }, rows.group(:source).sum(:visitors))
  end

  test "ロボット・先読み・HEAD・ログインしている人のダウンロードは数えない" do
    download headers: { "User-Agent" => "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)" }
    download headers: { "User-Agent" => "curl/8.4.0" }
    download headers: { "Sec-Purpose" => "prefetch" }
    head "/templates/rotation-sheet", headers: { "User-Agent" => BROWSER }
    assert_equal 0, DailyPageVisit.count

    sign_in_as users(:one)
    download
    assert_response :success
    assert_equal 0, DailyPageVisit.count
  end

  test "数字の画面に、ひな形のダウンロードの行が出る" do
    download referer: "https://app.rotepon.com/guide/break-rotation"
    download ip: "198.51.100.8"

    rows = Funnel.new(Date.current..Date.current).template_rows
    assert_equal [ [ TEMPLATE.label, 2, 2, 1 ] ], rows.map { |row| [ row.label, row.visitors, row.views, row.internal_visitors ] }

    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select "#funnel-template", text: "無料のひな形のダウンロード"
    assert_select "#funnel-template ~ div td", text: TEMPLATE.label
  end

  test "記事(表の近くと終わり)と一覧にダウンロードのリンクがあり、オレンジのボタンは申し込みの1つだけ" do
    get "/guide/break-rotation", headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select ".lp-prose a.lp-btn-outline[href=?][rel=nofollow]", "/templates/rotation-sheet", count: 2
    # 手動での組み方の表のすぐあと
    assert_select "#by-hand ~ .lp-formula + .lp-dl a[href=?]", "/templates/rotation-sheet"
    assert_select "a.lp-btn-primary", count: 1
    assert_select "a.lp-btn-primary[href=?]", "/templates/rotation-sheet", count: 0
    assert_includes css_select(".lp-prose").text, "ひな形（エクセル）を無料でダウンロードできます"

    get "/guide", headers: { "User-Agent" => BROWSER }
    assert_select "a.lp-btn-outline[href=?]", "/templates/rotation-sheet", count: 1
    assert_select "a.lp-btn-primary", count: 1

    # 記事を開いただけでは、ダウンロードとして数えない
    assert_equal 0, DailyPageVisit.where(page: TEMPLATE.visit_page).count
  end

  test "ダウンロードのアドレスは sitemap に入れず、robots.txt でも止めない" do
    get "/sitemap.xml"
    assert_not_includes response.body, "/templates/"
    get "/robots.txt"
    assert_no_match(%r{Disallow: /templates}, response.body)
  end
end
