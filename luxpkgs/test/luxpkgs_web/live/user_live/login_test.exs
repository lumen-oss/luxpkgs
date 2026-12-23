defmodule LuxpkgsWeb.UserLive.LoginTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Luxpkgs.AccountsFixtures

  describe "login page" do
    test "renders login page with OAuth provider", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/login")

      assert html =~ "Choose an OAuth Provider"
      assert html =~ "GitHub"
      assert html =~ "AT Protocol"
      assert html =~ ~s(id="atproto-login")
      assert html =~ ~s(name="handle")

      assert html =~
               "With an account you can publish packages, manage releases and API keys, and edit your profile."

      assert html =~ "your provider will show the permissions Luxpkgs asks for"
      assert html =~ "does not share a public email"
      assert html =~ "set up an authenticator app"
      assert html =~ "receive backup codes"
      assert html =~ "account recovery is not available yet"
      refute html =~ "contact an administrator"
    end
  end

  describe "re-authentication (sudo mode)" do
    setup %{conn: conn} do
      user = user_fixture()
      %{user: user, conn: log_in_user(conn, user)}
    end

    test "shows reauthentication message when logged in", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/login")

      assert html =~ "You need to reauthenticate"
    end
  end
end
