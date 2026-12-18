defmodule LuxpkgsWeb.PageLiveTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Luxpkgs.AccountsFixtures
  import Luxpkgs.AdminFixtures
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Packages

  test "shows curated featured packages when present", %{conn: conn} do
    scope = user_scope_fixture()
    admin = admin_fixture(%{role: :admin})
    curated = package_fixture(scope, %{name: "curated_package"})
    popular = package_fixture(scope, %{name: "popular_package"})
    release = release_fixture(scope, popular)
    curated_release = release_fixture(scope, curated)
    Enum.each(1..3, fn _ -> Packages.increment_release_download_count(release) end)

    assert {:ok, _} = Packages.feature_package(admin, curated)

    {:ok, view, _html} = live(conn, ~p"/")

    featured_html = view |> element("#featured-packages") |> render()
    assert featured_html =~ "curated_package"
    assert featured_html =~ "Featured"
    assert featured_html =~ Calendar.strftime(curated_release.inserted_at, "%b %d, %Y")
    refute featured_html =~ "popular_package"

    recent_html = view |> element("#recent-updates") |> render()
    refute recent_html =~ "curated_package"
    assert recent_html =~ "popular_package"
  end

  test "falls back to popular packages when none are curated", %{conn: conn} do
    scope = user_scope_fixture()
    popular = package_fixture(scope, %{name: "popular_package"})
    release = release_fixture(scope, popular)
    Enum.each(1..3, fn _ -> Packages.increment_release_download_count(release) end)

    {:ok, view, _html} = live(conn, ~p"/")

    featured_html = view |> element("#featured-packages") |> render()
    assert featured_html =~ "popular_package"
  end

  test "uses one package count across home and index and links Packages in the nav", %{
    conn: conn
  } do
    scope = user_scope_fixture()
    admin = admin_fixture(%{role: :admin})

    for _ <- 1..21 do
      package_fixture(scope)
    end

    hidden = package_fixture(scope)
    assert {:ok, _} = Packages.hide_package(admin, hidden)
    assert Packages.count_visible() == 21

    {:ok, home, _html} = live(conn, ~p"/")
    assert has_element?(home, "#total-packages", "21")
    assert home |> element("nav") |> render() =~ "Packages"

    {:ok, _index, html} = live(conn, ~p"/packages")
    assert html =~ "of 21 packages"
  end

  test "empty package states report the unfiltered package count", %{conn: conn} do
    scope = user_scope_fixture()
    package_fixture(scope, %{name: "empty_state_one"})
    package_fixture(scope, %{name: "empty_state_two"})

    {:ok, _view, html} = live(conn, ~p"/packages?search=no_such_package")
    assert html =~ "No packages found"
    assert html =~ "No packages match"
    assert html =~ "2 packages are available."
    assert html =~ "View All Packages"
  end

  test "empty catalog says no packages have been published", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/packages")
    assert html =~ "No packages available"
    assert html =~ "No packages have been published yet."
    refute html =~ "0 packages are available"
  end
end
