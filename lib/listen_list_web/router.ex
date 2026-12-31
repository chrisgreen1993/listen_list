defmodule ListenListWeb.Router do
  use ListenListWeb, :router

  import ListenListWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ListenListWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", ListenListWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{ListenListWeb.UserAuth, :require_authenticated}] do
      live "/saved", ReleaseLive.Saved, :index
      live "/account", UserLive.Account, :index
    end

    delete "/users/account", UserSessionController, :delete_account
  end

  scope "/", ListenListWeb do
    pipe_through :browser

    live_session :current_user,
      on_mount: [{ListenListWeb.UserAuth, :mount_current_scope}] do
      live "/", ReleaseLive.Index, :index
      live "/releases", ReleaseLive.Period, :index
      live "/search", ReleaseLive.Search, :index
      live "/users/log-in/:token", UserLive.Confirmation, :new
    end

    get "/newsletter/unsubscribe/:token", NewsletterController, :unsubscribe

    post "/users/log-in", UserSessionController, :request_login
    post "/users/log-in/confirm", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
  end

  if Application.compile_env(:listen_list, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ListenListWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
