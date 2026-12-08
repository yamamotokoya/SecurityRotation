require "test_helper"

# 試用中の案内メールの文面。金額・人数は Organization の定数から出る
class TrialMailerTest < ActionMailer::TestCase
  setup do
    # 住所が入った状態で確かめる(住所が無いときの扱いは別のテスト)
    @sender_address_was = Rails.application.config.x.sender_address
    Rails.application.config.x.sender_address = "東京都〇〇区〇〇1-2-3"
    Current.reset
    @organization = Organization.create!(name: "試用の会社", plan: "personal",
                                         trial_ends_at: Time.zone.local(2026, 12, 1, 20, 0))
    @user = @organization.users.create!(email_address: "trial@example.com", password: "password1",
                                        role: "admin", email_verified_at: Time.current)
  end

  teardown { Rails.application.config.x.sender_address = @sender_address_was }

  def bodies(mail) = [ mail.text_part.body.to_s, mail.html_part.body.to_s ]

  test "どの案内も、返信は問い合わせ先へ・止めるリンク・問い合わせ先が入る" do
    travel_to(Time.zone.local(2026, 11, 26, 9, 0)) do
      TrialMailDelivery::KINDS.each do |kind|
        mail = TrialMailer.public_send(kind, @user)
        assert_equal [ "trial@example.com" ], mail.to
        assert_equal [ "no-reply@rotepon.com" ], mail.from
        assert_equal [ Rails.application.config.x.support_email ], mail.reply_to
        token = @user.generate_token_for(:trial_mail_stop)
        assert_equal "<http://example.com/trial_mails/stop/#{token}>", mail["List-Unsubscribe"].value
        bodies(mail).each do |body|
          assert_includes body, "/trial_mails/stop/#{token}", kind
          assert_includes body, Rails.application.config.x.support_email, kind
          assert_includes body, "止めても、パスワードやお支払いのお知らせは届きます", kind
          assert_no_match(/最適|必ず|公平/, body, kind)
        end
      end
    end
  end

  test "2日目: 最初の3手順と、それぞれの画面へのリンク" do
    mail = TrialMailer.getting_started(@user)
    bodies(mail).each do |body|
      assert_includes body, "配置場所を登録する"
      assert_includes body, "その日の出勤者を選ぶ"
      assert_includes body, "配置から時間割まで作る"
      assert_includes body, "http://example.com/posts"
      assert_includes body, "http://example.com/staffs"
      assert_includes body, "http://example.com/rotation"
    end
  end

  test "6日目: 共有リンク・現場のルール・スタッフからの報告の画面へのリンク。アンケート(試用の延長)の案内は入れない" do
    mail = TrialMailer.tips(@user)
    bodies(mail).each do |body|
      assert_includes body, "LINE"
      assert_includes body, "http://example.com/rotation_groups/board"
      assert_includes body, "http://example.com/site_rule/edit"
      assert_includes body, "http://example.com/staff_reports"
      assert_not_includes body, "アンケート" # 送信者の住所が要る案内なので、住所の要らない6日目には入れない
      assert_not_includes body, "延び"
    end
  end

  test "10日目: アンケートに答えると試用が延びる日付・今の試用の終わり・1回だけ・アンケートへのリンク" do
    travel_to(Time.zone.local(2026, 11, 26, 9, 0)) do
      mail = TrialMailer.survey_invite(@user)
      assert_equal "【ローテポン】アンケートに答えると、試用が12月15日（火）まで延びます", mail.subject
      bodies(mail).each do |body|
        assert_includes body, "12月15日（火）まで"
        assert_includes body, "今の試用は12月1日（火）まで"
        assert_includes body, "延びるのは1回だけです"
        assert_includes body, "http://example.com/feedbacks/new"
        assert_includes body, "1日数万人が訪れる施設で20年"
      end
    end
  end

  test "13日目: 試用の終わり・答えると延びること・終わってからでは延びないこと・法人の機能が使えなくなること" do
    travel_to(Time.zone.local(2026, 11, 30, 9, 0)) do
      mail = TrialMailer.survey_last_call(@user)
      assert_equal "【ローテポン】試用は12月1日（火）までです（アンケートに答えると延びます）", mail.subject
      bodies(mail).each do |body|
        assert_includes body, "12月15日（火）まで"
        assert_includes body, "試用が終わってから答えても延びない"
        assert_includes body, "無料プラン（1日の出勤#{Organization::FREE_ATTENDANCE_LIMIT}人まで）"
        assert_includes body, "法人プランにするまで使えなくなります（データは残ります）"
        assert_includes body, "http://example.com/feedbacks/new"
      end
    end
  end

  test "試用の終わりの案内: 残りの日数と日付、試用のあとの2つのプラン(無料・法人)の人数と金額を定数から出し、法人の機能が使えなくなると書く。個人プランは出さない" do
    travel_to(Time.zone.local(2026, 11, 26, 9, 0)) do
      mail = TrialMailer.trial_ending(@user)
      assert_equal "【ローテポン】試用は残り5日です（12月1日（火）まで）", mail.subject
      bodies(mail).each do |body|
        assert_includes body, "12月1日（火）"
        assert_includes body, "あと5日"
        assert_includes body, "1日の出勤#{Organization::FREE_ATTENDANCE_LIMIT}人まで"
        assert_not_includes body, "個人プラン"
        assert_not_includes body, "月#{Organization::MONTHLY_PRICE_YEN}円"
        assert_not_includes body, "1日の出勤#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで"
        assert_includes body, "消えません"
        assert_not_includes body, "までに登録すれば"
        assert_not_includes body, "http://example.com/billing"
        assert_includes body, "http://example.com/apply?type=corporate"
        assert_includes body, "法人プラン（1事業所ごとに月#{Organization::CORPORATE_MONTHLY_PRICE_YEN.to_fs(:delimited)}円）"
        assert_includes body, "試用のうちに会社に頼んでおくと"
        assert_includes body, "http://example.com/for-company"
        assert_includes body, "法人プランにするまで使えなくなります（データは残ります）"
      end
    end
  end

  test "請求が遅れる期日(2026-12-08 より前に支払いを登録した会社のための境目)は、試用の終わりの49時間前の前の日。案内メールには出さない" do
    # 試用の終わりは12月1日 20:00、境目は11月29日 19:00。11月28日は一日中いつ登録しても遅れる
    # (試用中かどうかは今の時刻で見るので、試用中の日に固定して確かめる。本当の日付が試用の終わりを過ぎても落ちないように)
    travel_to(Time.zone.local(2026, 11, 26, 9, 0)) do
      assert_equal Date.new(2026, 11, 28), @organization.charge_deferred_signup_last_date
      assert @organization.defers_first_charge?(Time.zone.local(2026, 11, 28, 23, 59, 59))
      assert @organization.defers_first_charge?(Time.zone.local(2026, 11, 29, 18, 59))
      assert_not @organization.defers_first_charge?(Time.zone.local(2026, 11, 29, 19, 0))
    end

    travel_to(Time.zone.local(2026, 11, 28, 9, 0)) do
      bodies(TrialMailer.trial_ending(@user)).each { |body| assert_not_includes body, "料金がかかるのは試用が終わってから" }
    end
  end

  test "試用の終わりの案内: 境目が真夜中ちょうどでも、期日はその前の日" do
    @organization.update!(trial_ends_at: Time.zone.local(2026, 12, 3, 1, 0)) # 境目は11月30日 24:00 = 12月1日 0:00
    travel_to(Time.zone.local(2026, 11, 26, 9, 0)) do
      assert_equal Date.new(2026, 11, 30), @organization.charge_deferred_signup_last_date
      assert @organization.defers_first_charge?(Time.zone.local(2026, 11, 30, 23, 59, 59))
      assert_not @organization.defers_first_charge?(Time.zone.local(2026, 12, 1, 0, 0))
    end
  end

  test "支払いを登録したときに請求を遅らせるかは、案内メールの期日と同じ境目で決める" do
    travel_to(Time.zone.local(2026, 11, 29, 18, 59)) { assert @organization.defers_first_charge? }
    travel_to(Time.zone.local(2026, 11, 29, 19, 1)) { assert_not @organization.defers_first_charge? }
  end

  test "送信に失敗したら、案内メールだけ間隔をあけてやり直す" do
    assert_equal TrialMailDeliveryJob, TrialMailer.delivery_job
    assert_equal ActionMailer::MailDeliveryJob, UserMailer.delivery_job
    assert_equal ActionMailer::MailDeliveryJob, BillingMailer.delivery_job

    # 送信(Resend への受け渡し)が失敗したら、ジョブがもう一度積まれる
    TrialMailer.stub(:deliver_mail, ->(*) { raise Net::ReadTimeout }) do
      assert_enqueued_with(job: TrialMailDeliveryJob) do
        TrialMailDeliveryJob.perform_now("TrialMailer", "getting_started", "deliver_now", args: [ @user ])
      end
    end
    assert_empty ActionMailer::Base.deliveries
  end

  test "試用の終わりの案内: 試用の最後の日に送るときは「今日で終わります」、試用のあとの請求の話はしない" do
    travel_to(Time.zone.local(2026, 12, 1, 9, 0)) do
      mail = TrialMailer.trial_ending(@user)
      assert_equal "【ローテポン】試用は今日で終わります", mail.subject
      bodies(mail).each do |body|
        assert_includes body, "今日（12月1日（火））"
        assert_not_includes body, "料金がかかるのは試用が終わってから"
      end
    end
  end

  test "試用が終わったお知らせ: 無料プランの上限と、データは消えないこと・法人の機能・プランを選ぶ画面" do
    travel_to(Time.zone.local(2026, 12, 2, 9, 0)) do
      mail = TrialMailer.trial_ended(@user)
      bodies(mail).each do |body|
        assert_includes body, "12月1日（火）で終わり、無料プランになりました"
        assert_includes body, "出勤にできるのは#{Organization::FREE_ATTENDANCE_LIMIT}人まで"
        assert_includes body, "直近#{Organization::RECORD_VIEW_DAYS_FREE}日分"
        assert_not_includes body, "個人プラン"
        assert_not_includes body, "月#{Organization::MONTHLY_PRICE_YEN}円"
        assert_not_includes body, "#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで"
        assert_includes body, "そのまま残っています"
        assert_not_includes body, "http://example.com/billing"
        assert_includes body, "法人プランにするまで使えません。データは残っています。"
        assert_includes body, "http://example.com/plan_choice"
        assert_includes body, "会社に頼んで法人プランで使い続けられます"
        assert_includes body, "http://example.com/for-company"
      end
    end
  end

  test "金額・人数の定数を変えると、文面も変わる" do
    stub_const(Organization, :CORPORATE_MONTHLY_PRICE_YEN, 12_000) do
      stub_const(Organization, :FREE_ATTENDANCE_LIMIT, 7) do
        travel_to(Time.zone.local(2026, 11, 26, 9, 0)) do
          body = TrialMailer.trial_ending(@user).text_part.body.to_s
          assert_includes body, "月12,000円"
          assert_includes body, "1日の出勤7人まで"
        end
      end
    end
  end

  test "案内を止めた人には、どの案内も届かない" do
    @user.update!(trial_mails_stopped_at: Time.current)
    TrialMailDelivery::KINDS.each do |kind|
      assert_emails(0) { TrialMailer.public_send(kind, @user).deliver_now }
    end
  end

  private

  def stub_const(klass, name, value)
    original = klass.const_get(name)
    klass.send(:remove_const, name)
    klass.const_set(name, value)
    yield
  ensure
    klass.send(:remove_const, name)
    klass.const_set(name, original)
  end
end
