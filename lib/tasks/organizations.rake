# 法人プランへの切り替え(手作業)。法人プランはメールで申し込みを受け、
# Stripe から請求書を送ったあとに、運営者がこのタスクで切り替える。
#   bin/rails "organizations:corporate[会社のID]"
# 切り替えたあと、個人プランのカードの定期支払い(Stripe)を「期間の終わりに解約」にして、法人の料金と
# 二重に請求しないようにする(PersonalSubscriptionStopper。止めるのは個人プランの price のものだけ)。
# Stripe に届かなかったときも法人への切り替えは済ませ、止まっていないものを「注意:」で出す。
# そのときは Stripe のダッシュボードで解約するか、もう一度このタスクを流す(2回流しても大丈夫)。
# 解約などで個人プランに戻すときは
#   bin/rails "organizations:personal[会社のID]"
# 本番では kamal app exec 'bin/rails "organizations:corporate[3]"' のように実行する。
# 会社のIDは organizations:list で確かめられる。
# namespace の中で def self.〜 と書くと rake 全体(main)にメソッドが足され、
# ほかのタスクと名前がぶつかることがあるので、小さなモジュールにまとめる
module OrganizationsTask
  module_function

  def find_organization(args, task_name)
    id = args[:id].presence || abort("会社のIDを指定してください: bin/rails \"organizations:#{task_name}[1]\"")
    organization = Organization.find_by(id:) || abort("ID #{id} の会社は見つかりませんでした。")
    # 見本(登録なしのお試し。DemoSite の先頭)は数時間で消えるので、プランを切り替えない
    abort("ID #{id} は見本（登録なしのお試し）の会社です。切り替えられません。") if organization.demo?
    organization
  end

  def describe(organization)
    users = organization.users.order(:id).pluck(:email_address).join(", ")
    "ID #{organization.id}「#{organization.name}」 プラン: #{organization.plan} / 支払いの状態: #{organization.subscription_status || 'なし'}" \
      " / 現場 #{organization.sites.count}つ / ログインできる人 #{organization.users.count}人（#{users}）"
  end
end

namespace :organizations do
  desc "会社の一覧(ID・プラン・ログインできる人)を表示する。見本は数だけ"
  task list: :environment do
    Organization.without_demos.order(:id).each { |organization| puts OrganizationsTask.describe(organization) }
    # 見本(登録なしのお試し。DemoSite の先頭)は数時間で消えるので、一覧に並べず数だけ出す
    demos = Organization.demos.count
    puts "ほかに見本（登録なしのお試し）が#{demos}社あります（数時間で消えるので一覧に出しません）。" if demos.positive?
  end

  desc "会社を法人プランに切り替える"
  task :corporate, [ :id ] => :environment do |_t, args|
    organization = OrganizationsTask.find_organization(args, "corporate")
    organization.update!(plan: "corporate")
    puts "法人プランに切り替えました。"
    puts OrganizationsTask.describe(organization)
    # 個人プランのカードの月額を止める(二重に請求しないため)。失敗しても切り替えは済んでいる
    result = PersonalSubscriptionStopper.call(organization)
    result.lines.each { |line| puts line }
    puts "上の「注意:」のものは止まっていません。対応してください。" if result.failed?
  end

  desc "会社を個人プランに戻す(現場・ログインできる人が多いときは、いちばん先の現場・管理者だけ使え、ほかは残るが使えない)"
  task :personal, [ :id ] => :environment do |_t, args|
    organization = OrganizationsTask.find_organization(args, "personal")
    organization.update!(plan: "personal")
    puts "個人プランに戻しました。"
    puts OrganizationsTask.describe(organization)
    puts "1日の出勤の上限: #{organization.attendance_limit || 'なし'}人"
    if organization.sites.count > Organization::PERSONAL_SITE_LIMIT || organization.users.count > Organization::PERSONAL_USER_LIMIT
      puts "注意: 現場かログインできる人が個人プランの上限より多いです。使えるのは、いちばん先に作った現場と、" \
           "いちばん先に登録した管理者だけです。ほかの現場・ログインできる人のデータは残りますが、法人プランに戻すまで使えません" \
           "(ほかの人はログインできず、ほかの現場は開けません)。"
    end
  end
end
