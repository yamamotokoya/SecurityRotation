# 紹介ページ(LP)の画面で使う。
module LandingHelper
  # ローテポンの公式アカウント(紹介ページ・現場の手引きのフッターと、構造化データの sameAs に出す)。
  # 名前は文字のリンクで出す(各社のロゴの画像は使わない)
  SOCIAL_ACCOUNTS = [
    [ "X", "https://x.com/rotepon_jp" ],
    [ "Threads", "https://www.threads.com/@rotepon_jp" ],
    [ "Instagram", "https://www.instagram.com/rotepon_jp" ]
  ].freeze

  # 紹介ページ・現場の手引きに1つ置く、会社(サービス)の構造化データ(JSON-LD)
  def organization_json_ld
    data = {
      "@context" => "https://schema.org",
      "@type" => "Organization",
      "name" => "ローテポン",
      "url" => SearchEnginesController.canonical_url("/"),
      "logo" => SearchEnginesController.canonical_url("/icon.png"),
      "sameAs" => SOCIAL_ACCOUNTS.map(&:last)
    }
    tag.script(json_escape(data.to_json).html_safe, type: "application/ld+json")
  end

  # LP に付いて来た utm_source(例: 共有リンクからの share)を、申し込みのボタンの先へ引き継ぐための値。
  # 数字の画面で、その経路から来た人が申し込みの画面まで進んだかを分けて見るため(DailyPageVisit の先頭)。
  # 英数字と . _ - の40字までだけを通し、それ以外・無いときは nil(リンクに何も付けない)
  def carried_utm_source
    value = DailyPageVisit.utm_source_of(params[:utm_source])
    value.presence unless value == DailyPageVisit::OTHER
  end
end
