require "test_helper"
require "fugit"

# 個人プランの試用中の案内メール(決まりは TrialMailDelivery の先頭)。
# 11月1日 20:00 に申し込んだ会社: 試用は12月1日 20:00 まで
class TrialMailDeliveryTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  SIGNED_UP_AT = Time.zone.local(2026, 11, 1, 20, 0)

  setup do
    # 住所が入った状態で確かめる(住所が無いときの扱いは別のテスト)
    @sender_address_was = Rails.application.config.x.sender_address
    Rails.application.config.x.sender_address = "東京都〇〇区〇〇1-2-3"
    Current.reset # ジョブはリクエストの外(現場が決まっていない)で動く
    ActionMailer::Base.deliveries.clear
    @organization = Organization.create!(name: "試用の会社", plan: "personal", trial_ends_at: SIGNED_UP_AT + Organization::TRIAL_DAYS.days)
    @site = Site.create!(name: "試用の現場", organization: @organization)
    @admin = @organization.users.create!(email_address: "trial@example.com", password: "password1",
                                         role: "admin", email_verified_at: SIGNED_UP_AT)
  end

  teardown { Rails.application.config.x.sender_address = @sender_address_was }

  # その日の朝9時にジョブが動いたとして、送ったメール
  def run_at(month, day, hour: 9)
    ActionMailer::Base.deliveries.clear
    travel_to(Time.zone.local(2026, month, day, hour, 0)) do
      perform_enqueued_jobs { SendTrialMailsJob.perform_now }
    end
    ActionMailer::Base.deliveries
  end

  def sent_kinds = @organization.trial_mail_deliveries.order(:id).pluck(:kind)

  test "申し込んだ日には送らず、翌朝に最初の3手順を送る" do
    assert_empty run_at(11, 1, hour: 21)
    mails = run_at(11, 2)
    assert_equal 1, mails.size
    assert_equal [ "trial@example.com" ], mails.first.to
    assert_includes mails.first.subject, "3つの手順"
    assert_equal %w[getting_started], sent_kinds
  end

  test "4通をそれぞれの日に1回だけ送り、ジョブが何度動いても二重に送らない" do
    expected = { [ 11, 2 ] => "3つの手順", [ 11, 7 ] => "便利な使い方", [ 11, 26 ] => "試用は残り5日", [ 12, 2 ] => "無料プランになりました" }
    expected.each do |(month, day), subject|
      mails = run_at(month, day)
      assert_equal 1, mails.size, "#{month}/#{day}"
      assert_includes mails.first.subject, subject
      assert_empty run_at(month, day, hour: 10), "同じ日にもう一度動いても送らない #{month}/#{day}"
      assert_empty run_at(month, day + 1), "翌日にも送らない #{month}/#{day}"
    end
    assert_equal TrialMailDelivery::KINDS, sent_kinds
  end

  test "毎朝動いても、届くのは4通の日だけ" do
    sent_days = (Date.new(2026, 11, 1)..Date.new(2026, 12, 15)).select { |date| run_at(date.month, date.day).any? }
    assert_equal [ Date.new(2026, 11, 2), Date.new(2026, 11, 7), Date.new(2026, 11, 26), Date.new(2026, 12, 2) ], sent_days
  end

  test "送り損ねた日があっても、幅の中なら次の回で取り戻す" do
    assert_equal 1, run_at(11, 5).size # 2日目の分を5日目に
    assert_equal 1, run_at(11, 15).size # 7日目の分を15日目に
    mails = run_at(11, 29) # 25日目の分を試用の終わる2日前に
    assert_equal 1, mails.size
    assert_includes mails.first.subject, "残り2日"
    assert_equal 1, run_at(12, 8).size # 31日目の分を、終わる日の7日後に
    assert_equal TrialMailDelivery::KINDS, sent_kinds
  end

  test "古すぎる案内は送らない" do
    # 2日目の案内は7日目の幅になったら送らず、7日目の案内に進む
    mails = run_at(11, 7)
    assert_equal 1, mails.size
    assert_equal %w[tips], sent_kinds
    # 7日目の案内は25日目の幅になったら送らない
    @organization.trial_mail_deliveries.delete_all
    mails = run_at(11, 26)
    assert_includes mails.first.subject, "残り5日"
    assert_equal %w[trial_ending], sent_kinds
    # 25日目の案内は、試用が終わったら送らない(終わった日の夜に動いても送らない)
    @organization.trial_mail_deliveries.delete_all
    assert_empty run_at(12, 1, hour: 21)
    assert_empty sent_kinds
    # 31日目の案内は、終わる日の7日後を過ぎたら送らない
    assert_empty run_at(12, 9)
    assert_empty sent_kinds
  end

  test "時間割を作った会社には、2日目の案内を送らない(7日目からは送る)" do
    Current.set(site: @site) do
      ScheduleRecord.create!(work_date: SIGNED_UP_AT.to_date, start_time: "09:00", end_time: "10:00", slot_type: "duty")
    end
    Current.reset
    assert @organization.schedule_made?
    assert_empty run_at(11, 2)
    assert_equal 1, run_at(11, 7).size
  end

  test "時間割のコマがある会社も、時間割を作った会社として数える" do
    assert_not @organization.schedule_made?
    RotationGroup.unscoped.where(id: schedule_slots(:one).rotation_group_id).update_all(site_id: @site.id)
    assert @organization.schedule_made?
    assert_empty run_at(11, 2)
  end

  test "法人・complimentary には送らない" do
    @organization.update!(plan: "corporate")
    assert_empty run_at(11, 2)
    @organization.update!(plan: "complimentary")
    assert_empty run_at(11, 26)
    assert_empty sent_kinds
  end

  test "支払いを登録した会社には、どの日の案内も送らない" do
    @organization.update!(stripe_subscription_id: "sub_test", subscription_status: "trialing")
    [ [ 11, 2 ], [ 11, 7 ], [ 11, 26 ], [ 12, 2 ] ].each { |m, d| assert_empty run_at(m, d), "#{m}/#{d}" }
  end

  test "支払いを登録したあと解約した会社にも、支払いの案内は送らない" do
    @organization.update!(stripe_subscription_id: "sub_test", subscription_status: "canceled")
    assert_empty run_at(11, 26)
    assert_empty run_at(12, 2)
  end

  test "試用の終わる日が無い会社(rake で作った会社など)には送らない" do
    @organization.update!(trial_ends_at: nil)
    [ [ 11, 2 ], [ 11, 7 ], [ 11, 26 ], [ 12, 2 ] ].each { |m, d| assert_empty run_at(m, d), "#{m}/#{d}" }
  end

  test "案内を止めた人には送らず、記録も残さない" do
    @admin.update!(trial_mails_stopped_at: SIGNED_UP_AT)
    assert_empty run_at(11, 2)
    assert_empty run_at(11, 7)
    assert_empty sent_kinds
  end

  test "アドレスの確認が済んでいない人には送らず、幅の中で確認が済めば次の回で届く" do
    @admin.update!(email_verified_at: nil)
    assert_empty run_at(11, 2)
    assert_empty sent_kinds
    @admin.update!(email_verified_at: Time.zone.local(2026, 11, 2, 12, 0))
    assert_equal 1, run_at(11, 3).size
  end

  test "送る相手は会社の管理者だけ。現場の責任者には送らない" do
    @organization.users.create!(email_address: "manager@example.com", password: "password1",
                                role: "manager", email_verified_at: SIGNED_UP_AT)
    mails = run_at(11, 2)
    assert_equal [ [ "trial@example.com" ] ], mails.map(&:to)
  end

  test "送る順番待ちのあいだに止めた人には届かない" do
    travel_to(Time.zone.local(2026, 11, 2, 9, 0)) { SendTrialMailsJob.perform_now }
    @admin.update!(trial_mails_stopped_at: Time.current)
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs
    assert_empty ActionMailer::Base.deliveries
  end

  test "同じ会社・同じ案内の記録は1つしか作れない" do
    @organization.trial_mail_deliveries.create!(kind: "tips", sent_at: Time.current)
    assert_raises(ActiveRecord::RecordNotUnique) do
      @organization.trial_mail_deliveries.create!(kind: "tips", sent_at: Time.current)
    end
  end

  test "毎朝9時(日本時間)に動くよう、定期実行に入っている" do
    task = YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "send_trial_mails")
    assert_equal "SendTrialMailsJob", task["class"]
    cron = Fugit.parse(task["schedule"])
    assert_equal "0 9 * * * Asia/Tokyo", cron.to_cron_s
    # サーバーの時計が UTC でも、日本時間の9時(UTC の0時)に動く
    next_run = cron.next_time(EtOrbi.parse("2026-11-13 12:00:00 UTC")).to_t.utc
    assert_equal Time.utc(2026, 11, 14, 0, 0), next_run
  end

  test "送信者の住所が入るまでは、25日目・31日目の案内を送らず、記録も残さない。2日目・7日目は送る" do
    Rails.application.config.x.sender_address = nil
    assert_equal 1, run_at(11, 7).size # 7日目は送る
    assert_empty run_at(11, 26) # 25日目は送らない
    assert_equal %w[tips], sent_kinds
    # 住所を入れたら、幅の中なら次の回から届く
    Rails.application.config.x.sender_address = "東京都〇〇区〇〇1-2-3"
    mails = run_at(11, 27)
    assert_equal 1, mails.size
    assert_includes mails.first.text_part.body.to_s, "東京都〇〇区〇〇1-2-3"
  end
end
