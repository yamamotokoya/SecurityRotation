# 紹介ページ(LP)・申し込みの画面を見た人を数える(DailyPageVisit・VisitorMemory の先頭)。
#
#   count_page_visit :landing, only: :show
#
# 画面を返したあと(after_action)に数える。ログインしている人は数えない。
# 数える処理が失敗しても、画面はそのまま出す(DailyPageVisit.record が例外を外に出さない)
# あわせて、はじめて来たときの来た元を Cookie に残す(FirstTouch の先頭。申し込みに写して1件ずつ見分ける)
module PageVisitCounting
  extend ActiveSupport::Concern

  class_methods do
    def count_page_visit(page, only:)
      after_action(only:) { count_page_visit(page) }
    end
  end

  private

  def count_page_visit(page)
    return unless response.status == 200
    return if authenticated?

    DailyPageVisit.record(page: page.to_s, request:)
    FirstTouch.remember(page:, request:, cookies:)
  rescue StandardError => e
    Rails.error.report(e, handled: true, context: { page: })
  end
end
