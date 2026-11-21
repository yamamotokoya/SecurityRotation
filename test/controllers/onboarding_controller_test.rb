require "test_helper"

class OnboardingControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "チェックリストとヒントは、非表示にすると消え、「使い方」で戻る" do
    get rotation_path
    assert_select "#onboarding"
    get manage_posts_path
    assert_select ".onboarding-hint"

    post dismiss_onboarding_path
    assert users(:one).reload.onboarding_dismissed_at
    get rotation_path
    assert_select "#onboarding", count: 0
    get manage_posts_path
    assert_select ".onboarding-hint", count: 0

    post reopen_onboarding_path
    assert_nil users(:one).reload.onboarding_dismissed_at
    get rotation_path
    assert_select "#onboarding"
  end

  # 見出しの下の説明を1行に縮めた分は、慣れるまでのヒントに移してある
  test "見出しの下から移した説明は、ヒントに出て、閉じると消える" do
    get manage_posts_path
    assert_select ".onboarding-hint", text: /「ローテーション」でまとめます/
    # 毎日見る配置場所の画面は、説明を1行にして、ヒントの枠は出さない
    get posts_path
    assert_select ".onboarding-hint", count: 0
    # 毎日見る出勤登録も、説明を1行にして、ヒントの枠は出さない
    get staffs_path
    assert_select ".onboarding-hint", count: 0
    get day_templates_path
    assert_select ".onboarding-hint", text: /配置場所の画面の「ひな形・ほかの日からコピー」で保存し、当てはめます/

    post dismiss_onboarding_path
    get day_templates_path
    assert_select ".onboarding-hint", count: 0
    assert_select ".page-subtitle", text: "その日に必要な配置場所の組み合わせです。"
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
