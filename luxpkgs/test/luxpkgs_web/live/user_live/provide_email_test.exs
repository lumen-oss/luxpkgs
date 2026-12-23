defmodule LuxpkgsWeb.UserLive.ProvideEmailTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  describe "provide email page" do
    test "redirects to login with a flash when the signup token is missing", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/login", flash: flash}}} =
               live(conn, ~p"/provide-email")

      assert flash["error"] == "Your signup session expired. Please try authenticating again."
    end

    test "renders the email form and rationale with a signup token", %{conn: conn} do
      conn =
        conn
        |> init_test_session(%{})
        |> put_session(:oauth_signup_token, %{provider: :github, info: %{nickname: "newcomer"}})

      {:ok, _lv, html} = live(conn, ~p"/provide-email")

      assert html =~ "Email Required"
      assert html =~ "Authenticated via GitHub"
      assert html =~ "Because your provider did not share a public email"
      assert html =~ "not shown on your public profile"
      refute html =~ "contact an administrator"
    end
  end
end
