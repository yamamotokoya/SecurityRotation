Rails.application.routes.draw do
  # rotepon.com・www.rotepon.com で来た人は、同じページの app.rotepon.com へ移す(名刺や口コミで打たれるアドレス)。
  # ほかのどの道より先に置く
  constraints(host: /\A(www\.)?rotepon\.com\z/) do
    match "(*path)", via: :all, format: false,
      to: redirect(status: 301) { |_params, request| "https://app.rotepon.com#{request.fullpath}" }
  end

  # 開発中に送ったメールを見る
  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?

  # 個人での申し込み・メールアドレスの確認・パスワードの再設定
  get "signup", to: "registrations#new", as: :signup
  post "signup", to: "registrations#create"
  resource :email_verification, only: :create
  get "email_verification/:token", to: "email_verifications#show", as: :verify_email
  resources :passwords, param: :token, only: %i[new create edit update]
  # 試用中の案内メールを止める(ログイン不要。メールのリンクの署名つきトークンで本人を確かめる)
  get "trial_mails/stop/:token", to: "trial_mail_stops#show", as: :trial_mail_stop
  post "trial_mails/stop/:token", to: "trial_mail_stops#create"
  # 月額の支払い(Stripe)
  resource :billing, only: :show, controller: "billing" do
    post :checkout
    post :portal
  end
  post "stripe/webhook", to: "stripe_webhooks#create"
  # 法人プランの申し込み(ログイン不要)。個人を選んだ人は /signup・/billing へ案内する
  get "apply", to: "corporate_applications#new", as: :apply
  post "apply", to: "corporate_applications#create"
  get "apply/thanks", to: "corporate_applications#thanks", as: :apply_thanks
  # 登録なしで触れる見本(DemoSite の先頭)。紹介ページのボタンから始め(POST)、帯のボタンで終える(DELETE)。
  # アドレスを直接開いた(GET)ときは紹介ページへ
  resource :demo, only: %i[create destroy]
  # 見本の続きから自分の試用に切り替える(DemoSwitch の先頭)。/demo/switch/new で入れて、POST /demo/switch
  resource :demo_switch, path: "demo/switch", only: %i[new create]
  get "demo", to: redirect("/")
  # イベント会社向けの紹介ページ(ログイン不要。LandingController の先頭)
  get "event", to: "landing#event", as: :event_landing
  # 「会社に頼む」ための1枚(ログイン不要)。個人で試した人が、上司・事務所に渡す法人プランの案内
  get "for-company", to: "for_companies#show", as: :for_company
  # 運営者だけが見る数字の画面(LP を見た人から支払いまで)。ほかの人には「見つからない」を返す
  get "numbers", to: "funnels#show", as: :funnel
  # 運営者の申し込みの一覧(個人の申し込みと法人の申し込み)と、テストの印の付け外し
  get "numbers/signups", to: "operator_signups#index", as: :operator_signups
  patch "numbers/signups/organizations/:id/test", to: "operator_signups#mark_organization", as: :operator_signup_test
  patch "numbers/signups/applications/:id/test", to: "operator_signups#mark_application", as: :operator_application_test
  # 検索エンジン向け(出す・出さないページは SearchEnginesController の先頭)
  get "robots.txt", to: "search_engines#robots", format: false, as: :robots
  get "sitemap.xml", to: "search_engines#sitemap", format: false, as: :sitemap
  # 現場の手引き(ログイン不要の記事。中身は GuideArticle の先頭)
  get "guide", to: "guides#index", as: :guides
  get "guide/:slug", to: "guides#show", as: :guide, constraints: { slug: /[a-z0-9-]+/ }
  # 無料のひな形(エクセル)のダウンロード(ログイン不要。中身は FreeTemplate の先頭)
  get "templates/:slug", to: "templates#show", as: :free_template, constraints: { slug: /[a-z0-9-]+/ }, format: false
  # 利用規約・プライバシーポリシー・特定商取引法に基づく表記
  get "terms", to: "pages#terms"
  get "privacy", to: "pages#privacy"
  get "tokushoho", to: "pages#tokushoho"
  # ★ 追加: 管理者ログイン(パスワード再設定はメール送信の設定が無いため未提供)
  resource :session, only: %i[new create destroy]
  # ★ 追加: 編集する日付の切り替え
  resource :work_date, only: :update
  # 操作する現場の切り替え
  resource :current_site, only: :update
  # 会社の設定(管理者だけ): 会社名・現場・ユーザー・会社の名簿
  resource :organization, only: %i[show update] do
    resources :sites, only: %i[create update destroy]
    resources :users, only: %i[create update destroy]
    resources :staffs, only: :destroy, controller: "roster_staffs"
  end
  # ★ 追加: 隊員向けの閲覧専用リンク。管理者が発行し、隊員はログイン不要で見られる
  resource :share_link, only: :create
  get "s/:token", to: "shared_schedules#show", as: :shared_schedule
  # スタッフからの報告(匿名可)。スタッフは共有リンクの画面から送り、責任者・管理者が一覧で見る
  get "s/:token/report", to: "shared_reports#new", as: :shared_report
  post "s/:token/report", to: "shared_reports#create"
  resources :staff_reports, only: %i[index update destroy] do
    collection do
      patch :acceptance # 今の現場で報告を受け付けるか(オン・オフ)
    end
  end
  # トラブル報告(法人プランだけ)。会社の管理者と現場の責任者が、現場で起きたことを同じページで見る。
  # 写真は、ログインと見る権限を確かめてから返す(Active Storage の署名つき URL は使わない)
  resources :trouble_reports, only: %i[index new create show update destroy] do
    resources :comments, only: %i[create destroy], controller: "trouble_report_comments"
    resources :photos, only: :show, controller: "trouble_report_photos"
  end
  # 現場のルール(今の現場)。責任者・管理者が書き、スタッフは共有リンクの画面で読む
  # 現場の登録(初めて使う人が申し込みのすぐあとに、現場名と始業・終業を決めて最初の現場を作る)
  resource :site_setup, only: %i[new create], path: "site/setup"
  resource :site_rule, only: %i[edit update]
  # 勤務を分ける(早番・遅番など。SiteShift の先頭)。会社の管理者と、その現場の責任者が変えられる
  resources :sites, only: [] do
    resource :shifts, only: %i[edit update], controller: "site_shifts"
  end
  resources :posts do
    member do
      post :toggle_activation # ★ 追加：個別の本日の必要/不要切り替え
    end
    collection do
      get :manage # 配置場所の登録・編集(最初に1回決める画面。一覧は毎日の「必要」の切り替え)
      post :toggle_group_activation # 循環グループ単位で、その日の必要/不要をまとめて切り替える
    end
  end
  resources :staffs do
    collection do
      get :manage # スタッフの登録・編集(最初・人が増えたときの画面。一覧(index)は毎日の出勤登録)
      post :import # /staffs/import へのPOSTリクエストを許可
      post :paste_confirm # エクセルから貼り付けた名簿を読み、確認画面を出す
      post :paste_save    # 貼り付けた名簿の確認画面から、スタッフを登録する
      patch :default_sort # 一覧の並び順を、この現場の既定にする
      patch :grade_settings # スタッフの評価の目安(この現場)
      post :attend        # チェックを付けた人をまとめて出勤にする
      post :attend_previous # 前の日(直近で出勤のあった日)と同じ人を出勤にする
    end
    member do
      post :toggle_attendance # ★ 追加：個別の本日の出勤/休み切り替え
      patch :attendance # 勤務を分けた現場で、勤務ごとの出勤を付ける・外す(site_shift_id と on)
    end
  end

  resources :ng_pairs, only: [ :index, :create, :destroy ]

  # 配置の画面(確かめる・直す)。毎朝押すのは［配置から時間割まで作る］(daily_plan)の1つ。
  # 以前の［自動で配置する］(create。配置だけ)は 2026-11-26 に外した
  resource :rotation, only: [ :show, :update ] do
    # 「配置から時間割まで作る」(自動配置と時間割の作成を1回で。DailyPlanBuilder#call)
    post :daily_plan
  end
  # 「使い方」のページ(ログインした人向け。上の帯の「使い方」から開く)
  get "help", to: "help#show", as: :help
  # ★ 追加: はじめにやることのチェックリストと、サンプルデータ
  resource :onboarding, only: [], controller: "onboarding" do
    post :dismiss
    post :reopen
    post :load_sample
    delete :clear_sample
  end
  # 試用のアンケート(個人プランの管理者が答える。試用中に答えると試用が延びる。Feedback の先頭)
  resources :feedbacks, only: %i[new create] do
    collection { post :dismiss }
  end
  # 試用のあとにプランを選ぶ画面(Organization の先頭)
  resource :plan_choice, only: %i[show create]

  # トップページ: ログイン中の人は配置画面、ログインしていない人には紹介ページ(LP)を出す。
  # 有効なログインの記録(cookie の session_id)があるかで振り分ける
  constraints ->(request) { Session.exists?(id: request.cookie_jar.signed[:session_id]) } do
    root "rotations#show" # トップページを配置画面に変更
  end
  get "/", to: "landing#show", as: :landing
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html
  # 前の「時間割の設定」の URL(ブックマーク・開いたままのタブ)は、ローテーションの［編集］へ(2026-11-27 に画面をまとめた)
  get "rotation_groups/:id/edit_settings", to: redirect("/rotation_groups/%{id}/edit"), constraints: { id: /\d+/ }
  resources :rotation_groups do
    member do
      post :generate_schedule # 時間割の自動生成アクション
      patch :update_time_slot # 時間割の特定のコマだけ交代時間を変更
      post :add_staff # 未配属の出勤メンバーをドラッグ&ドロップでこのグループに加入させる
      patch :swap_staff_schedules # 名前を2人押す(ドラッグで重ねる)と、2人の1日の担当を丸ごと入れ替える(StaffDaySwap)
      get :edit_sequence   # 循環の並び順（休憩を挟んだ巡回順）編集画面
      patch :update_sequence
      post :copy_shift # 勤務を分けた現場の［早番と同じにする］(最初の勤務の交代の間隔・ローテーション順を ?shift= の勤務へ写す)
    end
    collection do
      post :generate_by_code # 自動配置画面からの一括生成（rotation_group_codeごとにグループを作り分ける）
      get :board # 全グループの時間割マトリクスを1画面にまとめて表示
      # 未配属の出勤の人の欄の［入れる］ボタン。入れるローテーションは選んだ rotation_group_id(中身は member の add_staff と同じ)
      post :add_staff, as: :add_staff_to
    end
  end

  # 休憩回しの範囲(現場ごと)の切り替え。配置の画面の［全体で回す｜ローテーションごと］から送る。
  # 前の「休憩回しの登録」の画面(設定▾の中)は 2026-11-28 に外した。開いたままのタブ・ブックマークは配置の画面へ
  resource :relief_setting, only: :update
  get "relief_setting", to: redirect("/rotation")

  # 時間割の記録(その日その時間その場所に誰がいたか)と、その日のメモ
  get "records", to: "records#show", as: :records
  # 時間割の記録・出勤の一覧の CSV 書き出し(法人・complimentary だけ)
  get "records/export", to: "record_exports#show", as: :record_export
  resources :day_notes, only: :create

  # 休憩が少なめの人(責任者向け。時間割の画面のボタンから開く。RestHistoriesController の先頭)
  resource :rest_history, only: :show

  resources :schedule_slots, only: [ :update ] do
    member do
      patch :swap
      patch :change # マスを「休憩」か「必要な時間の配置場所」に変える・元に戻す(ScheduleOverride の先頭)
    end
  end
  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
