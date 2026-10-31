require "test_helper"

class OnboardingControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "チェックリストとヒントは、非表示にすると消え、「使い方」で戻る" do
    get rotation_path
    assert_select "#onboarding"
    get posts_path
    assert_select ".onboarding-hint"

    post dismiss_onboarding_path
    assert users(:one).reload.onboarding_dismissed_at
    get rotation_path
    assert_select "#onboarding", count: 0
    get posts_path
    assert_select ".onboarding-hint", count: 0

    post reopen_onboarding_path
    assert_nil users(:one).reload.onboarding_dismissed_at
    get rotation_path
    assert_select "#onboarding"
  end

  test "空の状態でサンプルデータを入れて、消せる" do
    RotationGroup.destroy_all
    Post.destroy_all
    Staff.destroy_all

    get rotation_path
    assert_select "button", text: /サンプルデータを入れる/

    post load_sample_onboarding_path
    assert_redirected_to rotation_path(anchor: "onboarding")
    assert SampleData.loaded?
    get rotation_path
    assert_select "button", text: "サンプルデータを消す"

    delete clear_sample_onboarding_path
    assert_not SampleData.loaded?
  end

  test "データがあるとサンプルは入れられない" do
    post load_sample_onboarding_path
    assert_redirected_to rotation_path
    assert_not SampleData.loaded?
  end
end
