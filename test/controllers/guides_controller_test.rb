require "test_helper"
require "minitest/mock"

# 現場の手引き(/guide)の一覧と記事(GuidesController・GuideArticle の先頭)
class GuidesControllerTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  ARTICLE = GuideArticle.find_by_slug("break-rotation")
  PLACEMENT = GuideArticle.find_by_slug("support-staff-placement")
  CHART = GuideArticle.find_by_slug("placement-chart")
  BALANCE = GuideArticle.find_by_slug("break-balance")
  BRIEFING = GuideArticle.find_by_slug("new-staff-briefing")
  TROUBLE = GuideArticle.find_by_slug("guard-trouble-law")
  KASUHARA = GuideArticle.find_by_slug("customer-harassment-law")
  FILMING = GuideArticle.find_by_slug("customer-filming-staff")
  DISTANCE = GuideArticle.find_by_slug("regular-customer-distance")
  QUEUE = GuideArticle.find_by_slug("queue-management")
  VIGILANCE = GuideArticle.find_by_slug("vigilance-rotation")
  COMPARISON = GuideArticle.find_by_slug("break-comparison")
  STAGE = GuideArticle.find_by_slug("staff-stage-leadership")
  NEAR_MISS = GuideArticle.find_by_slug("near-miss-heinrich")
  SAFETY = GuideArticle.find_by_slug("psychological-safety")
  LABOR_BREAK = GuideArticle.find_by_slug("labor-law-break")
  EVALUATION = GuideArticle.find_by_slug("staff-evaluation-record")
  CONSECUTIVE = GuideArticle.find_by_slug("consecutive-work-overtime")
  HANDOVER = GuideArticle.find_by_slug("leader-day-off-handover")

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def visit(path, ip: "203.0.113.9", referer: nil)
    headers = { "User-Agent" => BROWSER, "REMOTE_ADDR" => ip }
    headers["Referer"] = referer if referer
    get path, headers:
  end

  test "一覧: ログインなしで開け、記事へのリンク・canonical・説明がある" do
    visit "/guide"
    assert_response :success
    assert_select "h1", "現場の手引き"
    assert_select "a[href=?]", "/guide/break-rotation", text: ARTICLE.title
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide", count: 1
    assert_select "meta[property='og:url'][content=?]", "https://app.rotepon.com/guide"
    assert_select "meta[name=description][content]", count: 1
  end

  test "記事: 題名・説明・canonical・構造化データを持ち、下に申し込みのボタンがある" do
    visit "/guide/break-rotation"
    assert_response :success
    assert_select "title", "#{ARTICLE.title} | ローテポン"
    assert_select "h1", ARTICLE.title
    assert_select "meta[name=description][content=?]", ARTICLE.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/break-rotation", count: 1
    assert_select "meta[property='og:type'][content=article]"

    data = css_select("script[type='application/ld+json']").map { |node| JSON.parse(node.text) }
    article = data.find { |item| item["@type"] == "Article" }
    assert_equal [ ARTICLE.title, ARTICLE.updated_on.iso8601, "https://app.rotepon.com/guide/break-rotation" ],
                 article.values_at("headline", "dateModified", "mainEntityOfPage")

    # オレンジのボタンは1つだけ(申し込み)
    assert_select "a.lp-btn-primary", count: 1
    assert_select "a.lp-btn-primary[href=?]", signup_path, text: "#{Organization.trial_label}無料で試す"
    # 本文の言葉の決まり
    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body) # 「手で〜」ではなく「手動で〜」(「作り手です」は除く)
  end

  # アプリの「班」(循環グループ)は、画面では「ローテーション」と呼ぶ(2026-11-21)。
  # 人のまとまり・人の役目の「班」(班長・班のリーダー・その日の班の一員・現場で班が分かれる)だけは残す
  test "紹介ページ・法人向け・記事では、アプリの機能を「班」と呼ばない" do
    people_words = %w[班長 班のリーダー その日の班の一員 班が分かれて]
    [ "/", "/for-company", "/guide", *GuideArticle::ALL.map { |article| "/guide/#{article.slug}" } ].each do |path|
      visit path
      assert_response :success
      text = people_words.inject(response.body) { |body, word| body.gsub(word, "") }
      assert_not_includes text, "班", path
    end
  end

  test "一覧: 記事は新しい順に並ぶ" do
    visit "/guide"
    assert_equal GuideArticle.all.map(&:path), css_select(".lp-guide-item h2 a").map { |a| a["href"] }
    # 一覧(ALL)は公開日の新しい順(同じ日なら、あとから足した記事が上)
    dates = GuideArticle.all.map(&:published_on)
    assert_equal dates.sort.reverse, dates
    assert_equal "/guide/staff-evaluation-record", css_select(".lp-guide-item h2 a").first["href"]
  end

  test "記事(初めての人への教え方): 題名・説明・canonical を持ち、言葉の決まりを守り、ほかの記事とつながる" do
    visit "/guide/new-staff-briefing"
    assert_response :success
    assert_select "title", "#{BRIEFING.title} | ローテポン"
    assert_select "h1", BRIEFING.title
    assert_select "meta[name=description][content=?]", BRIEFING.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/new-staff-briefing", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    # 2本目・4本目の記事と、ひな形のダウンロードへ
    assert_select ".lp-prose a[href=?]", "/guide/support-staff-placement"
    assert_select ".lp-prose a[href=?]", "/guide/break-balance"
    assert_select ".lp-prose a.lp-dl-btn[href=?][rel=nofollow]", FreeTemplate.find_by_slug("rotation-sheet").path

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 席].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 書き換えても知らせは届かないと書く(共有リンクは開いたときの時間割を出すだけ)
    assert_includes body, "スタッフのスマホに知らせは届きません"

    visit "/guide/support-staff-placement"
    assert_select ".lp-prose a[href=?]", "/guide/new-staff-briefing"
  end

  test "記事(リーダーが休みの日の引き継ぎ): 題名・説明・canonical を持ち、言葉の決まりを守り、言い切らず、ほかの記事とつながる" do
    visit "/guide/leader-day-off-handover"
    assert_response :success
    assert_select "title", "#{HANDOVER.title} | ローテポン"
    assert_select "h1", HANDOVER.title
    assert_select "meta[name=description][content=?]", HANDOVER.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/leader-day-off-handover", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    %w[/guide/psychological-safety /guide/near-miss-heinrich /guide/staff-stage-leadership].each { |path| assert_select ".lp-prose a[href=?]", path }

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 席 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 弱い NG は無い・自動配置は備考を見ない・ログインの人数はプランで変わる、と書く。出典を書く
    assert_includes body, "自動配置は備考の中身までは見ません"
    assert_includes body, "「できれば離す」という弱い指定はまだない"
    assert_includes body, "お試しのあとの無料プランでは、ログインできる人は1人です"
    assert_includes body, "Nonaka, I. (1994)"
  end

  test "記事(評価と実績): 題名・説明・canonical を持ち、言葉の決まりを守り、給料が上がると約束せず、できないことも書く" do
    visit "/guide/staff-evaluation-record"
    assert_response :success
    assert_select "title", "#{EVALUATION.title} | ローテポン"
    assert_select "h1", EVALUATION.title
    assert_select "meta[name=description][content=?]", EVALUATION.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/staff-evaluation-record", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    %w[/guide/staff-stage-leadership /guide/break-comparison].each { |path| assert_select ".lp-prose a[href=?]", path }

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 席 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 給料を決めるのは会社。国の単価は参考で、賃金を縛らない
    assert_includes body, "給料が上がるとは限りません"
    assert_includes body, "会社が払う給料を縛るものではありません"
    # 評価は配置のためのもので本人には見せない(Staff の先頭)。実績を残す専用の機能はまだ無い
    assert_includes body, "給料のための評価ではありません。スタッフ本人には見えません"
    assert_includes body, "実績を一覧にしたりする機能は、まだありません"
    assert_includes body, "Vroom, V. H. (1964)"
  end

  test "記事(連続勤務・割増): 題名・説明・canonical を持ち、言葉の決まりを守り、法改正を決まったことにせず、できないことも書く" do
    visit "/guide/consecutive-work-overtime"
    assert_response :success
    assert_select "title", "#{CONSECUTIVE.title} | ローテポン"
    assert_select "h1", CONSECUTIVE.title
    assert_select "meta[name=description][content=?]", CONSECUTIVE.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/consecutive-work-overtime", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    %w[/guide/labor-law-break /guide/vigilance-rotation /guide/break-balance].each { |path| assert_select ".lp-prose a[href=?]", path }

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 席 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", "").gsub("措置", ""))
    # 連続勤務の規制はまだ案。決まったら記事を直す
    assert_includes body, "2026年12月24日の時点では、まだ決まっていません"
    # 作り手の体験はまだ聞いていないので、体験として書かない
    assert_not_includes body, "私の現場"
    # ローテポンは日数・労働時間を数えない・割増を計算しない。13時間の知らせは実装の目安と同じ
    assert_includes body, "連続勤務の日数や労働時間を数えて知らせたり、割増賃金を計算したりはしません"
    assert_includes body, "#{Staff::LONG_SHIFT_MINUTES / 60}時間を超える人"
  end

  test "記事(労働基準法の休憩): 題名・説明・canonical を持ち、言葉の決まりを守り、言い切らず、条文の出典と、ほかの記事へのリンクがある" do
    visit "/guide/labor-law-break"
    assert_response :success
    assert_select "title", "#{LABOR_BREAK.title} | ローテポン"
    assert_select "h1", LABOR_BREAK.title
    assert_select "meta[name=description][content=?]", LABOR_BREAK.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/labor-law-break", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    %w[/guide/break-rotation /guide/break-balance /guide/vigilance-rotation].each { |path| assert_select ".lp-prose a[href=?]", path }
    assert_select ".lp-prose a[href=?]", "https://laws.e-gov.go.jp/law/322AC0000000049"

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 席 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", "").gsub("措置", ""))
    # 作り手の工夫は本人の言葉のとおり。警備が一斉付与の例外の業種かは言い切らない
    assert_includes body, "短い時間ならほかの人が兼任できそうなときに、兼任させて、休憩を取らせていました"
    assert_includes body, "この記事では言い切れません"
    # ローテポンは法律の休憩の長さを判定しない・兼任は組まない・待機も数える、と書く
    assert_includes body, "労働基準法の決まりを満たしているかの判定はしません"
    assert_includes body, "兼任（1人で2か所を受け持つこと）も組みません"
  end

  test "記事(心理的安全性): 題名・説明・canonical を持ち、言葉の決まりを守り、言い切らず、ほかの記事とつながる" do
    visit "/guide/psychological-safety"
    assert_response :success
    assert_select "title", "#{SAFETY.title} | ローテポン"
    assert_select "h1", SAFETY.title
    assert_select "meta[name=description][content=?]", SAFETY.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/psychological-safety", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    assert_select ".lp-prose a[href=?]", "/guide/near-miss-heinrich"

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", "").gsub("位置", ""))
    # 悪い面(人間関係の不満が増えた)も書く。NGペアで不満がなくなるとは書かない。研究の出典を書く
    assert_includes body, "人間関係の不満を言われることが多くなりました"
    assert_includes body, "不満そのものがなくなるわけではない"
    assert_includes body, "Edmondson, A. (1999)"
  end

  test "記事(ヒヤリハット): 題名・説明・canonical を持ち、言葉の決まりを守り、言い切らず、ほかの記事とつながる" do
    visit "/guide/near-miss-heinrich"
    assert_response :success
    assert_select "title", "#{NEAR_MISS.title} | ローテポン"
    assert_select "h1", NEAR_MISS.title
    assert_select "meta[name=description][content=?]", NEAR_MISS.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/near-miss-heinrich", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    assert_select ".lp-prose a[href=?]", "/guide/vigilance-rotation"

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", "").gsub("位置", ""))
    # 比率は目安で疑問も出ていると書く。ヒヤリハットを記録する機能は無いと書く。共有リンクで誰でも読めることを注意する
    assert_includes body, "よく言われる目安"
    assert_includes body, "ヒヤリハットそのものを記録する機能はありません"
    assert_includes body, "外に出て困ることは書かないでください"
    assert_includes body, "Heinrich, H. W. (1931)"
  end

  test "記事(新人とベテランの任せ方): 題名・説明・canonical を持ち、言葉の決まりを守り、言い切らず、ほかの記事とつながる" do
    visit "/guide/staff-stage-leadership"
    assert_response :success
    assert_select "title", "#{STAGE.title} | ローテポン"
    assert_select "h1", STAGE.title
    assert_select "meta[name=description][content=?]", STAGE.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/staff-stage-leadership", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    %w[/guide/new-staff-briefing /guide/vigilance-rotation /guide/break-comparison].each { |path| assert_select ".lp-prose a[href=?]", path }

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 班].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    # 「立ち位置」は人を物のように扱う「置く」ではないので除く
    assert_no_match(/置[^場]/, body.gsub("配置", "").gsub("位置", ""))
    # 理論の裏付けがはっきりしないことを書く。評価の日数は例で、現場ごとに決められ、本人には見せないと書く
    assert_includes body, "研究ではこの型どおりの結果がはっきり出ていない"
    assert_includes body, "現場ごとに自由に決められます"
    assert_includes body, "評価はスタッフ本人には見せません"
    assert_includes body, "Hersey, P., & Blanchard, K. H. (1969)"
  end

  test "記事(休憩・配置場所の偏りへの不満): 題名・説明・canonical を持ち、言葉の決まりを守り、言い切らず、ほかの記事とつながる" do
    visit "/guide/break-comparison"
    assert_response :success
    assert_select "title", "#{COMPARISON.title} | ローテポン"
    assert_select "h1", COMPARISON.title
    assert_select "meta[name=description][content=?]", COMPARISON.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/break-comparison", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    assert_select ".lp-prose a[href=?]", "/guide/break-balance"

    body = css_select(".lp-prose").text
    # 「公平理論」「不公平」は理論の名前とスタッフの感じ方なので除いて、言い切りの「公平」が無いことを確かめる
    %w[最適 平等 隊員 ポスト 循環グループ 巡回順 置き場所 班長].each { |word| assert_not_includes body, word, word }
    assert_not_includes body.gsub("公平理論", "").gsub("不公平", ""), "公平"
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 日をまたいだ埋め合わせ・負担度で休憩を変えることは自動ではしないと書く。研究の出典を書く
    assert_includes body, "今は自動ではしません"
    assert_includes body, "Adams, J. S. (1965)"
  end

  test "記事(見張りの集中と交代の間隔): 題名・説明・canonical を持ち、言葉の決まりを守り、研究の出典と、ほかの記事へのリンクがある" do
    visit "/guide/vigilance-rotation"
    assert_response :success
    assert_select "title", "#{VIGILANCE.title} | ローテポン"
    assert_select "h1", VIGILANCE.title
    assert_select "meta[name=description][content=?]", VIGILANCE.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/vigilance-rotation", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    assert_select ".lp-prose a[href=?]", "/guide/new-staff-briefing"
    assert_select ".lp-prose a[href=?]", "/guide/regular-customer-distance"

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所 班長].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 作り手の工夫は研究ではなく個人の意見だと書く。研究の出典を書く
    assert_includes body, "あくまで私の個人的な意見"
    assert_includes body, "Mackworth, N. H. (1948)"
    # 負担度は知らせるだけで、自動で交代の間隔や休憩を変えるとは書かない
    assert_includes body, "変えるかどうかは、責任者が決めます"
  end

  test "記事(休憩の偏り): 題名・説明・canonical を持ち、言葉の決まりを守り、ほかの記事とつながる" do
    visit "/guide/break-balance"
    assert_response :success
    assert_select "title", "#{BALANCE.title} | ローテポン"
    assert_select "h1", BALANCE.title
    assert_select "meta[name=description][content=?]", BALANCE.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/break-balance", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    # 1本目・3本目の記事と、ひな形のダウンロードへ
    assert_select ".lp-prose a[href=?]", "/guide/break-rotation"
    assert_select ".lp-prose a[href=?]", "/guide/placement-chart"
    assert_select ".lp-prose a.lp-dl-btn[href=?][rel=nofollow]", FreeTemplate.find_by_slug("rotation-sheet").path

    body = css_select(".lp-prose").text
    # 「不公平感」はスタッフの感じ方を書く言葉なので除いて、言い切りの「公平」「平等」が無いことを確かめる
    %w[最適 必ず 公平 平等 隊員 ポスト 循環グループ 巡回順 置き場所].each { |word| assert_not_includes body.gsub("不公平感", ""), word, word }
    assert_no_match(/手で(?!す)/, body)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 日をまたいだ埋め合わせ・負担度で休憩の長さを変えることは、自動ではしないと書く
    assert_includes body, "ローテポンが休憩をそろえるのは、その日の中だけです"
    assert_includes body, "今は自動ではしません"
    # 日をまたいで休憩が少なめの人を確かめる一覧(RestHistory)を紹介する
    assert_includes body, "休憩が少なめの人"

    visit "/guide/break-rotation"
    assert_select ".lp-prose a[href=?]", "/guide/break-balance"
  end

  test "記事(配置表の作り方): 題名・説明・canonical を持ち、言葉の決まりを守り、ほかの記事とつながる" do
    visit "/guide/placement-chart"
    assert_response :success
    assert_select "title", "#{CHART.title} | ローテポン"
    assert_select "h1", CHART.title
    assert_select "meta[name=description][content=?]", CHART.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/placement-chart", count: 1
    assert_select "a.lp-btn-primary", count: 1
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    # 1本目・2本目の記事と、ひな形のダウンロードへ
    assert_select ".lp-prose a[href=?]", "/guide/break-rotation"
    assert_select ".lp-prose a[href=?]", "/guide/support-staff-placement"
    assert_select ".lp-prose a.lp-dl-btn[href=?][rel=nofollow]", FreeTemplate.find_by_slug("rotation-sheet").path
    # 横の列は記号(A・B・C)の配置表の例
    assert_select ".lp-rota-table thead th", text: "A"

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順 置き場所 GPS 動画].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    # 人に対して「置く」を使わない(「置き換え」などは使っていないので、「置」の字ごと見る)
    assert_no_match(/置[^場]/, body.gsub("配置", ""))
    # 実装に無いことを自動でやると書かない
    assert_includes body, "初めての人を特定の配置場所に入れない、とまでは自動では決めません"

    visit "/guide/break-rotation"
    assert_select ".lp-prose a[href=?]", "/guide/placement-chart"
  end

  test "記事(応援の配置): 題名・説明・canonical を持ち、言葉の決まりを守り、1本目の記事とつながる" do
    assert_equal Date.new(2026, 11, 17), PLACEMENT.published_on
    visit "/guide/support-staff-placement"
    assert_response :success
    assert_select "title", "#{PLACEMENT.title} | ローテポン"
    assert_select "h1", PLACEMENT.title
    assert_select "meta[name=description][content=?]", PLACEMENT.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/support-staff-placement", count: 1
    assert_select "a.lp-btn-primary", count: 1
    # 見出しは h2 から。目次のリンク先の見出しがある
    assert_select ".lp-prose h1", count: 0
    css_select(".lp-toc a").each { |a| assert_select ".lp-prose h2#{a['href']}", 1, a["href"] }
    # 休憩の回し方の記事と、ひな形のダウンロードへ
    assert_select ".lp-prose a[href=?]", "/guide/break-rotation"
    assert_select ".lp-prose a.lp-dl-btn[href=?][rel=nofollow]", FreeTemplate.find_by_slug("rotation-sheet").path

    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body)
    # 実装に無いことを「できる」と書かない(動画は付けられない・近くの配置場所は自動では見ない)
    assert_includes body, "動画は付けられません"
    assert_includes body, "どの配置場所とどの配置場所が近いかを知りません"
    assert_includes body, "時間割のコマごとに経験者がいるかまでは確かめません"
    # 作り手の指摘: 応援も自社のスタッフ。「次も来てほしい人」の章は置かない
    %w[自社のスタッフ 次も来てほしい].each { |word| assert_not_includes body, word, word }
    assert_select ".lp-prose h2#next-time", count: 0

    visit "/guide/break-rotation"
    assert_select ".lp-prose a[href=?]", "/guide/support-staff-placement"
  end

  test "記事: 個人の申し込みを閉じているあいだは、紹介ページと同じく法人の申し込みへ案内する" do
    Rails.env.stub(:production?, true) do
      visit "/guide/break-rotation"
    end
    assert_response :success
    assert_select "a.lp-btn-primary[href=?]", apply_path(type: "corporate"), text: "法人プランの申し込み"
    assert_select "a[href=?]", signup_path, count: 0
    assert_not_includes response.body, "、無料で体験"
  end

  test "記事: 来たときの utm_source を申し込みのボタンへ引き継ぐ" do
    visit "/guide/break-rotation?utm_source=x"
    assert_select "a.lp-btn-primary[href=?]", signup_path(utm_source: "x")
  end

  test "無い記事は 404" do
    visit "/guide/no-such-article"
    assert_response :not_found
    assert_equal 0, DailyPageVisit.count
  end

  test "一覧と記事を、記事ごとに分けて数える(ログイン中・ロボットは数えない)" do
    visit "/guide"
    visit "/guide/break-rotation", referer: "https://www.google.co.jp/"
    visit "/guide/break-rotation", referer: "https://www.google.co.jp/"
    visit "/guide/break-rotation", ip: "198.51.100.7", referer: "https://app.rotepon.com/guide"
    get "/guide/break-rotation", headers: { "User-Agent" => "Mozilla/5.0 (compatible; Googlebot/2.1)" }

    assert_equal({ "guide" => 1, "guide/break-rotation" => 2 }, DailyPageVisit.group(:page).sum(:visitors))
    assert_equal({ "guide" => 1, "guide/break-rotation" => 3 }, DailyPageVisit.group(:page).sum(:views))

    sign_in_as users(:one)
    assert_no_difference -> { DailyPageVisit.sum(:views) } do
      visit "/guide/break-rotation"
    end
    assert_response :success
  end

  test "数字の画面に、記事ごとの人数と検索から来た人が出る" do
    visit "/guide/break-rotation", referer: "https://www.google.co.jp/"
    visit "/guide/break-rotation", ip: "198.51.100.8"

    rows = Funnel.new(Date.current..Date.current).guide_rows
    assert_equal [ "記事の一覧", EVALUATION.title, CONSECUTIVE.title, HANDOVER.title, LABOR_BREAK.title, SAFETY.title, NEAR_MISS.title, STAGE.title, COMPARISON.title, VIGILANCE.title, QUEUE.title, DISTANCE.title, FILMING.title, KASUHARA.title, TROUBLE.title, BRIEFING.title, BALANCE.title, CHART.title, PLACEMENT.title, ARTICLE.title ], rows.map(&:label)
    assert_equal [ [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 0, 0, 0 ], [ 2, 2, 1 ] ], rows.map { |row| [ row.visitors, row.views, row.search_visitors ] }

    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select "#funnel-guide ~ div a[href=?]", "/guide/break-rotation", text: ARTICLE.title
  end

  test "紹介ページ・記事のフッターに、現場の手引きと公式アカウントへのリンクがある" do
    [ "/", "/guide", "/guide/break-rotation" ].each do |path|
      visit path
      assert_select ".lp-footer a[href=?]", "/guide", { count: 1 }, path
      assert_select ".lp-footer a[href=?][target=_blank][rel=noopener]", "https://x.com/rotepon_jp", { text: "X", count: 1 }, path
      # Threads・Instagram は 2026-12-08 にアカウントが停止になったので、リンクを出さない
      assert_select ".lp-footer a[href*=?]", "threads.com", { count: 0 }, path
      assert_select ".lp-footer a[href*=?]", "instagram.com", { count: 0 }, path
      organization = css_select("script[type='application/ld+json']").map { |node| JSON.parse(node.text) }
                       .find { |item| item["@type"] == "Organization" }
      assert_equal LandingHelper::SOCIAL_ACCOUNTS.map(&:last), organization["sameAs"], path
    end
  end
end
