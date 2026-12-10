defmodule LuxpkgsWeb.AdminLive.DashboardTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Luxpkgs.AccountsFixtures
  import Luxpkgs.AdminFixtures

  test "redirects users without admin access", %{conn: conn} do
    user = user_fixture()

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second))

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin")
  end

  test "redirects admins who have not verified their second factor", %{conn: conn} do
    user = user_fixture()
    admin_fixture(%{user: user})

    conn = log_in_user(conn, user)

    assert {:error, {:redirect, %{to: "/admin/verify"}}} = live(conn, ~p"/admin")
  end

  test "redirects admins with a stale second factor check", %{conn: conn} do
    user = user_fixture()
    admin_fixture(%{user: user})

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second) - 31 * 60)

    assert {:error, {:redirect, %{to: "/admin/verify"}}} = live(conn, ~p"/admin")
  end

  test "renders the dashboard for an active admin with a fresh check", %{conn: conn} do
    user = user_fixture()
    admin_fixture(%{user: user, role: :admin})

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second))

    assert {:ok, view, html} = live(conn, ~p"/admin")
    assert html =~ "Dashboard"
    assert html =~ user.username
    assert html =~ "admin"
    assert html =~ "Packages"
    assert html =~ "Recent activity"
    assert has_element?(view, "nav.dock")
    assert has_element?(view, "a[aria-current='page'][href='/admin']")
    assert has_element?(view, "#admin-theme-header")
    assert has_element?(view, "#admin-theme-sidebar")
    refute has_element?(view, "#theme-dropdown")

    assert view |> element("#stat-packages") |> render() =~
             "0 active, 0 hidden, 0 removed"

    assert view |> element("#stat-users") |> render() =~ "1 active admin"
    refute render(view) =~ "1 active admins"
  end

  test "moderators do not see recent admin activity", %{conn: conn} do
    user = user_fixture()
    admin_fixture(%{user: user, role: :moderator})

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second))

    {:ok, view, html} = live(conn, ~p"/admin")

    refute html =~ "Recent activity"
    refute html =~ "Quick actions"
    assert html =~ "Packages"
    assert has_element?(view, "#stat-packages")
    refute has_element?(view, "#stat-users")
  end

  test "recent activity refreshes when an audit event arrives", %{conn: conn} do
    user = user_fixture()
    admin_fixture(%{user: user, role: :admin})

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second))

    {:ok, view, _html} = live(conn, ~p"/admin")

    assert {:ok, _event} =
             Luxpkgs.Audit.record(%{
               type: :package,
               action: "package.hidden",
               actor_label: "late-actor",
               target_label: "some-package"
             })

    :sys.get_state(view.pid)

    assert render(view) =~ "late-actor"
  end

  test "redirects revoked admins", %{conn: conn} do
    user = user_fixture()
    admin_fixture(%{user: user, active: false})

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second))

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin")
  end
end
