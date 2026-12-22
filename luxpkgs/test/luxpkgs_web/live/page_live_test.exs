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
    Enum.each(1..3, fn _ -> Packages.increment_release_download_count(release) end)

    assert {:ok, _} = Packages.feature_package(admin, curated)

    {:ok, view, _html} = live(conn, ~p"/")

    assert view |> element("#most-downloaded") |> render() =~ "popular_package"

    new_packages_html = view |> element("#new-packages") |> render()
    assert new_packages_html =~ "popular_package"
    assert new_packages_html =~ "curated_package"

    featured_html = view |> element("#featured-packages") |> render()
    assert featured_html =~ "curated_package"
    refute featured_html =~ "popular_package"
  end

  test "shows the three package boards with links and formatted metrics", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "board_package"})
    release = release_fixture(scope, package)
    Luxpkgs.Repo.update_all(Luxpkgs.Packages.Release, set: [download_count: 2310])

    {:ok, view, html} = live(conn, ~p"/")

    assert has_element?(view, ~s(#most-downloaded a[href="/package/board_package"]))
    assert has_element?(view, "#most-downloaded .font-mono")

    most_downloaded_html = view |> element("#most-downloaded") |> render()
    assert most_downloaded_html =~ ~s(<span class="font-mono">2,310</span>)
    assert most_downloaded_html =~ "downloads"

    new_packages_html = view |> element("#new-packages") |> render()
    assert new_packages_html =~ "board_package"
    assert new_packages_html =~ to_string(release.version)
    assert new_packages_html =~ "Uploaded just now"

    featured_html = view |> element("#featured-packages") |> render()
    assert featured_html =~ "board_package"
    assert featured_html =~ ~s(<span class="font-mono">2,310</span>)
    assert featured_html =~ "Updated just now"

    assert html =~ "All 1 packages"
    assert html =~ "Browse by downloads, upload date, or maintainer picks."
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

  test "sorts by most downloads and puts pagination below the results", %{conn: conn} do
    scope = user_scope_fixture()

    packages =
      for i <- 1..13 do
        package_fixture(scope, %{name: "scan_#{String.pad_leading(Integer.to_string(i), 2, "0")}"})
      end

    [high, mid, low | _] = packages

    high_release =
      for {package, count} <- [{high, 5}, {mid, 3}, {low, 1}], reduce: nil do
        acc ->
          release = release_fixture(scope, package)
          for _ <- 1..count, do: Packages.increment_release_download_count(release)
          if package == high, do: release, else: acc
      end

    {:ok, view, html} = live(conn, ~p"/packages?sort=downloads")

    assert has_element?(view, "select[name='sort'] option[value='downloads'][selected]")
    assert html =~ Calendar.strftime(high_release.inserted_at, "%b %d, %Y")

    high_pos = :binary.match(html, high.name) |> elem(0)
    mid_pos = :binary.match(html, mid.name) |> elem(0)
    low_pos = :binary.match(html, low.name) |> elem(0)
    assert high_pos < mid_pos
    assert mid_pos < low_pos

    grid_pos =
      :binary.match(html, ~s(class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-6"))
      |> elem(0)

    pagination_pos = :binary.match(html, "flop-pagination") |> elem(0)
    assert grid_pos < pagination_pos
  end

  test "filter changes remove LiveView internal params from the URL", %{conn: conn} do
    scope = user_scope_fixture()
    package_fixture(scope, %{name: "clean_url_package"})

    {:ok, view, _html} = live(conn, ~p"/packages")

    render_change(view, "update_filter", %{
      "_target" => ["search"],
      "search" => "clean",
      "sort" => "recent"
    })

    assert_patch(view, ~p"/packages?search=clean&sort=recent")
  end

  test "submitting the search form patches the URL without a reload", %{conn: conn} do
    scope = user_scope_fixture()
    package_fixture(scope, %{name: "submit_search_pkg"})

    {:ok, view, _html} = live(conn, ~p"/packages")

    view
    |> form("form[phx-submit='update_filter']", %{
      "search" => "busted",
      "sort" => "downloads"
    })
    |> render_submit()

    assert_patch(view, ~p"/packages?search=busted&sort=downloads")
  end

  test "searches package descriptions with default and download sorting", %{conn: conn} do
    scope = user_scope_fixture()

    package_fixture(scope, %{
      name: "desc_match_pkg",
      summary: "Plain summary",
      description: "Find this uniquedescriptionword in the description"
    })

    package_fixture(scope, %{
      name: "desc_other_pkg",
      summary: "Plain summary",
      description: "Does not contain the term"
    })

    {:ok, _view, html} = live(conn, ~p"/packages?search=uniquedescriptionword")
    assert html =~ "desc_match_pkg"
    refute html =~ "desc_other_pkg"

    {:ok, _view, html} =
      live(conn, ~p"/packages?search=uniquedescriptionword&sort=downloads")

    assert html =~ "desc_match_pkg"
    refute html =~ "desc_other_pkg"
  end

  test "filters by author qualifier and keeps it through sorting and reset", %{conn: conn} do
    alice = user_scope_fixture()
    bob = user_scope_fixture()
    package_fixture(alice, %{name: "alice_author_pkg"})
    package_fixture(bob, %{name: "bob_author_pkg"})
    username = alice.user.username

    {:ok, view, html} = live(conn, ~p"/packages")

    assert html =~ "alice_author_pkg"
    assert html =~ "bob_author_pkg"
    refute has_element?(view, "select[name='author']")

    render_change(view, "update_filter", %{
      "search" => "author:#{username}",
      "sort" => "recent"
    })

    assert_patch(view, "/packages?search=author%3A#{username}&sort=recent")

    html = render(view)
    assert html =~ "alice_author_pkg"
    refute html =~ "bob_author_pkg"

    render_change(view, "update_filter", %{
      "search" => "alice author:#{username}",
      "sort" => "downloads"
    })

    assert_patch(
      view,
      "/packages?search=alice+author%3A#{username}&sort=downloads"
    )

    html = render(view)
    assert html =~ "alice_author_pkg"
    refute html =~ "bob_author_pkg"

    view
    |> element("a[href='/packages']", "Clear filters")
    |> render_click()

    assert_patch(view, ~p"/packages")

    html = render(view)
    assert html =~ "alice_author_pkg"
    assert html =~ "bob_author_pkg"
  end

  test "keeps an empty author qualifier in the search text", %{conn: conn} do
    scope = user_scope_fixture()
    package_fixture(scope, %{name: "literal_author_colon", description: "mentions author: here"})
    package_fixture(scope, %{name: "other_pkg"})

    {:ok, _view, html} = live(conn, "/packages?search=author%3A")

    assert html =~ "literal_author_colon"
    refute html =~ "other_pkg"
  end

  test "filters by label qualifier and keeps it through sorting and reset", %{conn: conn} do
    alice = user_scope_fixture()
    bob = user_scope_fixture()
    username = alice.user.username

    both = package_fixture(alice, %{name: "label_web_pkg", summary: "needle"})
    release_fixture(alice, both, metadata: %{"labels" => ["Web Framework", "Lua"]})
    web_only = package_fixture(bob, %{name: "label_web_only"})
    release_fixture(bob, web_only, metadata: %{"labels" => ["Web Framework"]})
    lua_only = package_fixture(bob, %{name: "label_lua_only"})
    release_fixture(bob, lua_only, metadata: %{"labels" => ["Lua"]})

    {:ok, view, html} = live(conn, ~p"/packages")

    assert html =~ "Search packages, author:username, label:slug"
    refute has_element?(view, "select[name='label']")
    refute has_element?(view, "select[name='author']")

    render_change(view, "update_filter", %{
      "search" => "label:web-framework",
      "sort" => "recent"
    })

    assert_patch(view, "/packages?search=label%3Aweb-framework&sort=recent")

    html = render(view)
    assert html =~ "label_web_pkg"
    assert html =~ "label_web_only"
    refute html =~ "label_lua_only"

    render_change(view, "update_filter", %{
      "search" => "needle author:#{username} label:web-framework label:lua",
      "sort" => "downloads"
    })

    assert_patch(
      view,
      "/packages?search=needle+author%3A#{username}+label%3Aweb-framework+label%3Alua&sort=downloads"
    )

    html = render(view)
    assert html =~ "label_web_pkg"
    refute html =~ "label_web_only"
    refute html =~ "label_lua_only"

    view
    |> element("a[href='/packages']", "Clear filters")
    |> render_click()

    assert_patch(view, ~p"/packages")

    html = render(view)
    assert html =~ "label_web_pkg"
    assert html =~ "label_web_only"
    assert html =~ "label_lua_only"
  end

  test "normalizes label qualifier values", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "label_norm_pkg"})
    release_fixture(scope, package, metadata: %{"labels" => ["Web Framework"]})
    package_fixture(scope, %{name: "label_plain_pkg"})

    {:ok, _view, html} = live(conn, "/packages?search=label%3AWeb_Framework")

    assert html =~ "label_norm_pkg"
    refute html =~ "label_plain_pkg"
  end

  test "keeps an empty label qualifier in the search text", %{conn: conn} do
    scope = user_scope_fixture()
    package_fixture(scope, %{name: "literal_label_colon", description: "mentions label: here"})
    package_fixture(scope, %{name: "label_other_pkg"})

    {:ok, _view, html} = live(conn, "/packages?search=label%3A")

    assert html =~ "literal_label_colon"
    refute html =~ "label_other_pkg"
  end

  test "shows related packages strip on exact package-name search", %{conn: conn} do
    scope = user_scope_fixture()
    target = package_fixture(scope, %{name: "search_rel_target"})

    release_fixture(scope, target, metadata: %{"labels" => ["ecosystem:neorg", "notes"]})

    for name <- ["rel_eco_one", "rel_eco_two"] do
      package = package_fixture(scope, %{name: name})
      release_fixture(scope, package, metadata: %{"labels" => ["ecosystem:neorg"]})
    end

    for name <- ["rel_sim_one", "rel_sim_two"] do
      package = package_fixture(scope, %{name: name})
      release_fixture(scope, package, metadata: %{"labels" => ["notes"]})
    end

    {:ok, view, html} = live(conn, ~p"/packages?search=search_rel_target")

    assert has_element?(view, ".related-search-strip")
    assert render(element(view, ".related-search-strip")) =~ "Related to search_rel_target"

    assert has_element?(
             view,
             ".related-search-strip a[href='/package/search_rel_target?tab=related']"
           )

    assert has_element?(
             view,
             ".related-search-strip .signal-badge.is-ecosystem",
             "Same ecosystem"
           )

    assert has_element?(
             view,
             ".related-search-strip .signal-badge.is-similar",
             "Similar purpose"
           )

    assert html =~ "rel_eco_one"
    assert html =~ "rel_eco_two"
    assert html =~ "rel_sim_one"
    assert html =~ "rel_sim_two"
  end

  test "hides related strip unless free text exactly matches a visible package name", %{
    conn: conn
  } do
    scope = user_scope_fixture()
    target = package_fixture(scope, %{name: "search_exact_pkg"})
    release_fixture(scope, target, metadata: %{"labels" => ["ecosystem:neorg"]})

    related = package_fixture(scope, %{name: "search_rel_other"})
    release_fixture(scope, related, metadata: %{"labels" => ["ecosystem:neorg"]})

    username = scope.user.username

    for search <- [
          "search_exact",
          "author%3A#{username}",
          "label%3Aecosystem-neorg",
          "search_exact_pkg+author%3A#{username}"
        ] do
      {:ok, view, _html} = live(conn, "/packages?search=#{search}")
      refute has_element?(view, ".related-search-strip")
    end

    plain = package_fixture(scope, %{name: "plain_exact_pkg"})
    {:ok, view, _html} = live(conn, ~p"/packages?search=#{plain.name}")
    refute has_element?(view, ".related-search-strip")
  end

  test "caps related strip at six cards and excludes main results", %{conn: conn} do
    scope = user_scope_fixture()
    target = package_fixture(scope, %{name: "search_cap_pkg"})

    release_fixture(scope, target, metadata: %{"labels" => ["ecosystem:neorg", "notes"]})

    for i <- 1..2 do
      package = package_fixture(scope, %{name: "cap_eco_#{i}"})
      release_fixture(scope, package, metadata: %{"labels" => ["ecosystem:neorg"]})
    end

    for i <- 1..5 do
      package = package_fixture(scope, %{name: "cap_sim_#{i}"})
      release_fixture(scope, package, metadata: %{"labels" => ["notes"]})
    end

    excluded = package_fixture(scope, %{name: "search_cap_pkg_eco"})
    release_fixture(scope, excluded, metadata: %{"labels" => ["ecosystem:neorg"]})

    {:ok, view, html} = live(conn, ~p"/packages?search=search_cap_pkg")
    strip_html = render(element(view, ".related-search-strip"))

    assert html =~ "Showing 2 of 2 packages"
    assert strip_html =~ "cap_eco_1"
    assert strip_html =~ "cap_eco_2"
    assert strip_html =~ "cap_sim_1"
    assert strip_html =~ "cap_sim_2"
    assert strip_html =~ "cap_sim_3"
    assert strip_html =~ "cap_sim_4"
    refute strip_html =~ "cap_sim_5"
    refute strip_html =~ "search_cap_pkg_eco"
  end
end
