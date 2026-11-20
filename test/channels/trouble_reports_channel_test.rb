require "test_helper"

# トラブル報告の「画面を新しくして」の合図: 署名つきの配り先の名前に加えて、
# 受け取る前に、その人がその配り先を見てよいかを確かめる(TroubleReportsChannel の先頭)
class TroubleReportsChannelTest < ActionCable::Channel::TestCase
  setup do
    Current.reset
    @admin = users(:one)
    @manager = users(:two) # 現場1の責任者
    @other_admin = User.create!(email_address: "other-admin@example.com", password: "password",
                                organization: organizations(:other), role: "admin")
  end

  def subscribe_to(user, streamables)
    stub_connection current_user: user
    subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name(streamables)
  end

  def org_stream(org) = TroubleReport.stream_for_organization(org)
  def site_stream(site) = TroubleReport.stream_for_site(site)

  test "管理者は自分の会社の分と、会社の現場の分を受け取れる" do
    subscribe_to(@admin, org_stream(organizations(:one)))
    assert subscription.confirmed?
    assert_has_stream "trouble:#{organizations(:one).to_gid_param}"

    subscribe_to(@admin, site_stream(sites(:two)))
    assert subscription.confirmed?
  end

  test "現場の責任者は担当の現場の分だけ。会社の分・担当でない現場の分は断る" do
    subscribe_to(@manager, site_stream(sites(:one)))
    assert subscription.confirmed?

    subscribe_to(@manager, org_stream(organizations(:one)))
    assert subscription.rejected?

    subscribe_to(@manager, site_stream(sites(:two)))
    assert subscription.rejected?
  end

  test "ほかの会社の配り先は、署名が正しくても断る" do
    subscribe_to(@other_admin, org_stream(organizations(:one)))
    assert subscription.rejected?
    subscribe_to(@other_admin, site_stream(sites(:one)))
    assert subscription.rejected?
    subscribe_to(@admin, org_stream(organizations(:other)))
    assert subscription.rejected?
    subscribe_to(@admin, site_stream(sites(:other)))
    assert subscription.rejected?
  end

  test "署名の無い名前・個人プランの会社は断る" do
    stub_connection current_user: @admin
    subscribe signed_stream_name: "#{organizations(:one).to_gid_param}:trouble_reports"
    assert subscription.rejected?

    # お試しのあとの個人プラン(お試し中はトラブル報告を使える)
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active")
    subscribe_to(@admin.reload, org_stream(organizations(:one)))
    assert subscription.rejected?
  end
end

# Turbo の既定の受け口(Turbo::StreamsChannel)では、トラブル報告の配り先(trouble: で始まる)を断る
# (config/initializers/turbo_streams_guard.rb)。それ以外の配り先は今まで通り受け付ける
class TurboStreamsGuardTest < ActionCable::Channel::TestCase
  tests Turbo::StreamsChannel

  test "トラブル報告の配り先は、署名が正しくても既定の受け口では断る" do
    stub_connection current_user: users(:one)
    [ TroubleReport.stream_for_organization(organizations(:one)), TroubleReport.stream_for_site(sites(:one)) ].each do |streamables|
      subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name(streamables)
      assert subscription.rejected?
    end
  end

  test "ほかの配り先は今まで通り受け付ける" do
    stub_connection current_user: users(:one)
    subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name([ sites(:one), :something ])
    assert subscription.confirmed?
  end
end
