require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module SecurityRotation
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # 「今日」を日本時間で決める(UTC のままだと 0〜9時に前の日扱いになる)
    config.time_zone = "Tokyo"
    # エラーメッセージなどを日本語で出す(文言は rails-i18n と config/locales/ja.yml)
    config.i18n.default_locale = :ja
    config.i18n.available_locales = [ :ja, :en ]
    # 時刻だけの列(コマの開始・終了など)は「08:00」をそのまま保存している。
    # 時差で変換すると 08:00 が 17:00 になるので、日時の列だけを変換する
    config.active_record.time_zone_aware_types = [ :datetime ]
    # お客さん向けに出す問い合わせ先(LP・特商法の表記・プライバシーポリシーなど)。
    # rotepon.com に届いたメールは転送サービスで運営者の受信箱へ送る
    config.x.support_email = "support@rotepon.com"
    # 送信者の住所(特定電子メール法。試用の案内メールの結びに出す)。バーチャルオフィスの住所(2026-11-24 から)。
    # 特定商取引法の表記の所在地・プライバシーポリシーのお問い合わせにも、この値を出す。
    # 空にすると住所を出さず、個人プランの案内を含むメール(TrialMailDelivery::ADDRESS_REQUIRED_KINDS)は送らない
    config.x.sender_address = "〒103-0026 東京都中央区日本橋兜町17-2 兜町第6葉山ビル4F"
    # Active Storage の既定の URL(/rails/active_storage/...)を作らない。署名つきの URL は、漏れると
    # ログインしていない人でも開けてしまうので、トラブル報告の写真はログインと権限を確かめる
    # TroubleReportPhotosController からだけ返す
    config.active_storage.draw_routes = false
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
