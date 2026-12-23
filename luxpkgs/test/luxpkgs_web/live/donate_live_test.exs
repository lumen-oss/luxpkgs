defmodule LuxpkgsWeb.DonateLiveTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Luxpkgs.AccountsFixtures
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Accounts
  alias Luxpkgs.Packages

  test "renders the donate page with real counts and panel layout", %{conn: conn} do
    scope = user_scope_fixture()
    package_fixture(scope, %{name: "donate_pkg"})

    package_fixture(scope, %{name: "donate_hidden"})
    |> Ecto.Changeset.change(status: :hidden)
    |> Luxpkgs.Repo.update!()

    {:ok, view, html} = live(conn, ~p"/donate")

    packages_count = Packages.count_visible()
    active_users = Accounts.user_count()

    assert packages_count == 1
    assert active_users >= 1

    assert html =~ "Fund the package manager Lua developers rely on."
    assert html =~ "Donate on OpenCollective"
    assert html =~ "Open source still has a bill."
    assert html =~ "Our Mission"
    assert html =~ "Make Your Contribution"
    assert html =~ "Meet the Team"
    assert html =~ "Thank You for Supporting Open Source"
    assert html =~ "Click to expand"
    assert html =~ "donation_modal.showModal()"
    assert html =~ "donation_modal.close()"
    assert html =~ "Support Luxpkgs"
    assert html =~ "Close donation dialog"
    assert has_element?(view, "#donation_modal.modal")
    assert html =~ "https://opencollective.com/embed/lumen-labs/donate"
    assert html =~ "/images/vhyrro.png"
    assert html =~ "Maintainer of all major Lumen Labs projects"
    assert html =~ "Core maintainer of Lux, lux.nvim and ecosystem integration."
    assert html =~ "designing interfaces that developers actually enjoy using."

    assert view |> element("#packages-count") |> render() =~ Integer.to_string(packages_count)
    assert view |> element("#active-users-count") |> render() =~ Integer.to_string(active_users)
    assert has_element?(view, "iframe[src='https://opencollective.com/embed/lumen-labs/donate']")

    refute html =~ "rounded-2xl"
    refute html =~ "backdrop-blur"
    refute html =~ "donation-gradient"
    refute html =~ "hero-glow"
    refute html =~ "1k+"
    refute html =~ "500+"
  end
end
