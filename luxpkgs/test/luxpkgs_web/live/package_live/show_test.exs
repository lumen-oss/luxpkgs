defmodule LuxpkgsWeb.PackageLive.ShowTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Luxpkgs.AccountsFixtures
  import Luxpkgs.ModerationFixtures
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Moderation
  alias Luxpkgs.Repo
  alias LuxpkgsWeb.RateLimit

  defp set_status!(package, status, note \\ nil) do
    package
    |> Ecto.Changeset.change(status: status, moderation_note: note)
    |> Repo.update!()
  end

  test "renders not found for an unknown package", %{conn: conn} do
    {:ok, _lv, html} = live(conn, ~p"/package/does-not-exist")

    assert html =~ "Package not found"
  end

  test "hidden packages are not found for anonymous visitors", %{conn: conn} do
    package = package_fixture(user_scope_fixture()) |> set_status!(:hidden)

    {:ok, _lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ "Package not found"
  end

  test "hidden packages are not found for other users", %{conn: conn} do
    package = package_fixture(user_scope_fixture()) |> set_status!(:hidden)
    %{conn: conn} = register_and_log_in_user(%{conn: conn})

    {:ok, _lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ "Package not found"
  end

  test "owners see a status banner and no download links", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    package = package_fixture(user_scope_fixture(user)) |> set_status!(:hidden, "Contains spam")

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ package.name
    assert html =~ "This package is hidden."
    assert html =~ "Contains spam"
    refute html =~ "Download .rock"
    refute has_element?(lv, "#package-install-command")
    refute has_element?(lv, "#package-global-install-command")
    refute has_element?(lv, "#package-luarocks-install-command")
  end

  test "active package leads with install commands and a secondary download link", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    release_fixture(scope, package)

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ "lx add #{package.name}"
    assert html =~ "Run this in your project directory"
    assert html =~ "Download .rock"
    refute html =~ "Download Latest"

    assert has_element?(lv, "#package-install-command")
    assert has_element?(lv, "#package-global-install-command")
    assert has_element?(lv, "#package-luarocks-install-command")
    assert has_element?(lv, "#install-methods-toggle[aria-expanded='false']")
    assert has_element?(lv, "#install-methods-panel[data-open='false']")
    assert has_element?(lv, ~s(a[href="/api/download/#{package.name}"]))

    install_position = :binary.match(html, "lx add #{package.name}") |> elem(0)
    download_position = :binary.match(html, "Download .rock") |> elem(0)
    assert install_position < download_position

    lv |> element("#install-methods-toggle") |> render_click()
    assert has_element?(lv, "#install-methods-toggle[aria-expanded='true']")
    assert has_element?(lv, "#install-methods-panel[data-open='true']")

    lv |> element("#install-methods-toggle") |> render_click()
    assert has_element?(lv, "#install-methods-toggle[aria-expanded='false']")
    assert has_element?(lv, "#install-methods-panel[data-open='false']")
  end

  test "owners can yank and unyank a release", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    scope = user_scope_fixture(user)
    package = package_fixture(scope)
    release = release_fixture(scope, package)
    release_id = release.id

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}?tab=versions")
    assert html =~ "Yank"

    lv
    |> element("button[phx-click='yank_release'][phx-value-id='#{release_id}']")
    |> render_click()

    assert Repo.get!(Luxpkgs.Packages.Release, release_id).yanked_at
    assert render(lv) =~ "Unyank"

    lv
    |> element("button[phx-click='unyank_release'][phx-value-id='#{release_id}']")
    |> render_click()

    refute Repo.get!(Luxpkgs.Packages.Release, release_id).yanked_at
  end

  test "yanked releases are skipped as the latest version", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    scope = user_scope_fixture(user)
    package = package_fixture(scope)
    release_fixture(scope, package, version: "1.0.0")

    release_fixture(scope, package,
      version: "2.0.0",
      yanked_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )

    {:ok, _lv, html} = live(conn, ~p"/package/#{package.name}")
    assert html =~ "v1.0.0"
    refute html =~ "v2.0.0"

    {:ok, versions_lv, _html} = live(conn, ~p"/package/#{package.name}?tab=versions")

    assert has_element?(
             versions_lv,
             "a[role='tab'][aria-selected='true'][href='/package/#{package.name}?tab=versions']"
           )

    assert has_element?(versions_lv, ".is-latest .version-number", "v1.0.0")
    assert has_element?(versions_lv, ".is-latest .badge", "Latest")
    assert has_element?(versions_lv, ".is-yanked-row .version-number", "v2.0.0")
    assert has_element?(versions_lv, ".is-yanked-row .badge", "Yanked")
  end

  test "anonymous visitors are prompted to sign in to report", %{conn: conn} do
    package = package_fixture(user_scope_fixture())

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "button[aria-label='Report package']")
    assert html =~ "Sign in to report this package to the moderators."
    refute has_element?(lv, "#report_package_modal form[phx-submit='report_package']")
  end

  test "owners cannot report their own package", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    package = package_fixture(user_scope_fixture(user))

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    refute has_element?(lv, "button[aria-label='Report package']")
    refute html =~ "Reported"
  end

  test "logged-in users can report a package from the header dialog", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    package = package_fixture(user_scope_fixture())

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "button[aria-label='Report package']")
    assert has_element?(lv, "#report_package_modal form[phx-submit='report_package']")
    refute has_element?(lv, "#package-report")
    assert html =~ "Choose a reason"

    html =
      lv
      |> element("#report_package_modal form[phx-submit='report_package']")
      |> render_submit(%{"reason" => "spam", "details" => "This is spam"})

    assert html =~ "Report submitted. A moderator will review it."
    assert html =~ "Reported"
    refute has_element?(lv, "#report_package_modal")
    refute has_element?(lv, "button[aria-label='Report package']")
    assert [report] = Moderation.list_reports()
    assert report.reporter_id == user.id
  end

  test "users with an open report see a reported badge", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    package = package_fixture(user_scope_fixture())
    report_fixture(user, package)

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ "Reported"
    assert has_element?(lv, "span[title='You already have an open report for this package.']")
    refute has_element?(lv, "button[aria-label='Report package']")
    refute has_element?(lv, "#report_package_modal")
  end

  test "report submissions are rate limited per user", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    package = package_fixture(user_scope_fixture())
    key = "user:report:#{user.id}"

    for _ <- 1..5 do
      assert {:allow, _count} = RateLimit.hit(:report, key)
    end

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    html =
      lv
      |> element("#report_package_modal form[phx-submit='report_package']")
      |> render_submit(%{"reason" => "spam"})

    assert html =~ "Too many reports. Try again later."
    assert Moderation.list_reports() == []
  end

  test "shows license, Lua, platforms, build and updated date", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      metadata: %{
        "license" => "MIT",
        "lua" => ">= 5.1",
        "platforms" => ["linux", "macosx", "!windows"],
        "build_type" => "cmake"
      }
    )

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ ">License<"
    assert html =~ "MIT"
    assert html =~ ">Lua<"
    assert html =~ "&gt;= 5.1"
    assert html =~ ">Platforms<"
    assert html =~ "Linux, macOS"
    refute html =~ "Not Windows"
    assert html =~ ">Build<"
    assert html =~ "cmake"
    assert html =~ ">Updated<"
    refute html =~ ">Created<"
    refute html =~ ">Package Name<"
    assert has_element?(lv, "h3", "Details")
  end

  test "hides missing metadata rows and omits the builtin build type", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      metadata: %{"build_type" => "builtin", "platforms" => ["!windows"]}
    )

    {:ok, _lv, html} = live(conn, ~p"/package/#{package.name}")

    refute html =~ ">License<"
    refute html =~ ">Lua<"
    refute html =~ ">Platforms<"
    refute html =~ ">Build<"
    assert html =~ ">Updated<"
  end

  test "shows homepage, issues and label chips from metadata", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      metadata: %{
        "homepage" => "https://example.com/pkg",
        "issues_url" => "http://example.com/pkg/issues",
        "labels" => [
          "testing",
          "lua",
          "a-very-long-label-that-should-be",
          "testing",
          "",
          42
        ]
      }
    )

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(
             lv,
             ~s{#package-links a[href="https://example.com/pkg"][target="_blank"][rel="noopener noreferrer"]},
             "Homepage"
           )

    assert has_element?(
             lv,
             ~s{#package-links a[href="http://example.com/pkg/issues"][target="_blank"][rel="noopener noreferrer"]},
             "Issues"
           )

    assert has_element?(
             lv,
             ~s{#package-links a.badge.badge-soft[href="/packages?search=label:testing"][title="testing"]},
             "testing"
           )

    assert has_element?(
             lv,
             ~s{#package-links a.badge.badge-soft[href="/packages?search=label:lua"][title="lua"]},
             "lua"
           )

    assert has_element?(
             lv,
             ~s{#package-links a.badge.badge-soft[href="/packages?search=label:a-very-long-label-that-should-be"][title="a-very-long-label-that-should-be"]},
             "a-very-long-label-tha..."
           )
  end

  test "ignores unsafe URLs and caps label chips", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      metadata: %{
        "homepage" => "javascript:alert(1)",
        "issues_url" => "data:text/html,<script>alert(1)</script>",
        "labels" => ["one", "two", "three", "four", "five", "six", "seven"]
      }
    )

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}")

    refute has_element?(lv, "#package-links a[target='_blank']")
    refute html =~ "javascript:alert"
    refute html =~ "data:text/html"

    for label <- ~w(one two three four five six) do
      assert has_element?(
               lv,
               ~s{#package-links a.badge.badge-soft[href="/packages?search=label:#{label}"][title="#{label}"]},
               label
             )
    end

    refute has_element?(lv, "#package-links a.badge.badge-soft", "seven")
  end

  test "hides the homepage, issues and label row when metadata is empty", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    release_fixture(scope, package, metadata: %{})

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    refute has_element?(lv, "#package-links")
  end

  test "lists system requirements from metadata", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    release_fixture(scope, package,
      metadata: %{
        "dependencies" => ["lua >= 5.1", "penlight >= 1.9", 42, "", "penlight >= 1.9"],
        "external_dependencies" => [
          %{"name" => "OPENSSL", "header" => "openssl/ssl.h", "library" => "ssl"},
          %{"name" => "ZLIB", "library" => "z"},
          %{"name" => "BROKEN"},
          "not-a-map"
        ]
      }
    )

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "#system-requirements")
    refute has_element?(lv, "#system-requirements li", "penlight >= 1.9")
    refute has_element?(lv, "#system-requirements li", "lua >= 5.1")
    assert has_element?(lv, "#system-requirements li", "OPENSSL")
    assert has_element?(lv, "#system-requirements li", "openssl/ssl.h, ssl")
    assert has_element?(lv, "#system-requirements li", "ZLIB")
    assert has_element?(lv, "#system-requirements li", "BROKEN")
  end

  test "caps system requirements to ten entries", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    external_dependencies = for i <- 1..15, do: %{"name" => "lib-#{i}"}

    release_fixture(scope, package, metadata: %{"external_dependencies" => external_dependencies})

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "#system-requirements li", "lib-10")
    refute has_element?(lv, "#system-requirements li", "lib-11")
  end

  test "hides system requirements when metadata is absent", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    release_fixture(scope, package, metadata: %{})

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    refute has_element?(lv, "#system-requirements")
  end

  test "caps long metadata values and platform lists", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    long_license = String.duplicate("L", 200)
    long_lua = String.duplicate("l", 200)
    long_build = String.duplicate("b", 200)
    long_system_dependency = String.duplicate("s", 200)
    platforms = for i <- 1..20, do: "platform-#{i}"

    release_fixture(scope, package,
      metadata: %{
        "license" => long_license,
        "lua" => long_lua,
        "build_type" => long_build,
        "platforms" => platforms,
        "external_dependencies" => [%{"name" => long_system_dependency}]
      }
    )

    {:ok, _lv, html} = live(conn, ~p"/package/#{package.name}")

    assert html =~ String.slice(long_license, 0, 77) <> "..."
    assert html =~ String.slice(long_lua, 0, 77) <> "..."
    assert html =~ String.slice(long_build, 0, 77) <> "..."
    assert html =~ String.slice(long_system_dependency, 0, 77) <> "..."
    refute html =~ long_license
    assert html =~ "platform-8"
    refute html =~ "platform-9"
  end

  test "shows installation commands with copy buttons", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    release_fixture(scope, package)

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "#package-install-command", "lx add #{package.name}")
    assert has_element?(lv, "#package-global-install-command", "lx install #{package.name}")

    assert has_element?(
             lv,
             "#package-luarocks-install-command",
             "luarocks install #{package.name}"
           )

    assert has_element?(lv, ~s{button[phx-click] span#package-install-command-copy-label}, "Copy")

    assert has_element?(
             lv,
             ~s{button[phx-click] span#package-global-install-command-copy-label},
             "Copy"
           )

    assert has_element?(
             lv,
             ~s{button[phx-click] span#package-luarocks-install-command-copy-label},
             "Copy"
           )
  end

  test "falls back to the detailed metadata description", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope, description: nil)
    release_fixture(scope, package, metadata: %{"detailed" => "Detailed **metadata** text."})

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "h2", "Description")
    assert has_element?(lv, ".prose strong", "metadata")
  end

  test "sanitizes markdown in the description fallback", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope, description: nil)

    release_fixture(scope, package,
      metadata: %{"detailed" => "Text <script>alert('x')</script> more."}
    )

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "h2", "Description")
    refute has_element?(lv, "script")
    assert render(lv) =~ "more."
  end

  test "hides the description card when it would repeat the summary", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope, description: nil, summary: "Same text")
    release_fixture(scope, package, metadata: %{"detailed" => "Same text"})

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    refute has_element?(lv, "h2", "Description")
  end

  test "shows an empty overview when the package has no releases", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "h3", "Details")
    assert has_element?(lv, "dd", "-")
    assert has_element?(lv, "dt", "Total versions")
    assert has_element?(lv, "dd", "0")
    refute has_element?(lv, "h2", "Versions")
  end

  test "shows an empty versions state when the package has no releases", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}?tab=versions")

    assert has_element?(lv, "#panel-versions")
    assert render(lv) =~ "No releases yet."
    refute has_element?(lv, ".versions-table")
  end

  test "flashes a confirmation after copying a command", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    release_fixture(scope, package)

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    html = render_hook(lv, "copy_command", %{})

    assert html =~ "Command copied to clipboard!"
  end

  test "package tabs switch graph panels and preserve URL state", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    dependency = package_fixture(scope)
    dependent = package_fixture(scope)
    create_graph_release(scope, dependency, "1.0.0")
    create_graph_release(scope, dependent, "1.0.0", ["#{package.name} >= 1.0"])
    create_graph_release(scope, package, "1.0.0", ["#{dependency.name} >= 1.0"])

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")
    assert has_element?(lv, ".package-workspace .workspace-tabbar[role='tablist']")
    assert has_element?(lv, "a[role='tab'][href='/package/#{package.name}?tab=versions']")

    assert has_element?(
             lv,
             "a[role='tab'][aria-selected='true'][href='/package/#{package.name}']"
           )

    assert has_element?(lv, "a[role='tab'][href='/package/#{package.name}?tab=dependencies']")
    assert has_element?(lv, "a[role='tab'][href='/package/#{package.name}?tab=dependents']")
    refute has_element?(lv, "[data-graph-panel]")

    {:ok, deps_lv, _html} =
      live(conn, ~p"/package/#{package.name}?tab=dependencies")

    assert has_element?(deps_lv, "[data-graph-panel][data-kind='dependencies']")

    assert has_element?(
             deps_lv,
             "#package-graph-stage[data-kind='dependencies'][data-graph-payload]"
           )

    assert has_element?(deps_lv, "#package-graph-canvas[phx-update='ignore']")
    assert has_element?(deps_lv, "select[name='version'] option[selected][value='1.0.0']")
    assert has_element?(deps_lv, "button[data-graph-fit]")
    assert has_element?(deps_lv, "[data-inspector-name]", package.name)
    assert has_element?(deps_lv, "[data-inspector-version]", "1.0.0")
    assert has_element?(deps_lv, "ul.sr-only li a[href='/package/#{dependency.name}']")

    {:ok, dependents_lv, _html} =
      live(conn, ~p"/package/#{package.name}?tab=dependents&version=1.0.0")

    assert has_element?(dependents_lv, "[data-graph-panel][data-kind='dependents']")
    assert has_element?(dependents_lv, "[data-inspector-meta]", "1 direct dependent")
    assert has_element?(dependents_lv, "ul.sr-only li a[href='/package/#{dependent.name}']")

    {:ok, invalid_tab_lv, _html} = live(conn, ~p"/package/#{package.name}?tab=unknown")

    assert has_element?(
             invalid_tab_lv,
             "a[role='tab'][aria-selected='true'][href='/package/#{package.name}']"
           )

    refute has_element?(invalid_tab_lv, "[data-graph-panel]")
  end

  test "version selector patches both graph tabs", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    dependency_a = package_fixture(scope)
    dependency_b = package_fixture(scope)
    create_graph_release(scope, dependency_a, "1.0.0")
    create_graph_release(scope, dependency_b, "1.0.0")
    create_graph_release(scope, package, "1.0.0", ["#{dependency_a.name} >= 1.0"])
    create_graph_release(scope, package, "2.0.0", ["#{dependency_b.name} >= 1.0"])

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}?tab=dependencies")
    assert has_element?(lv, "select[name='version'] option[selected][value='2.0.0']")
    assert has_element?(lv, "ul.sr-only li a[href='/package/#{dependency_b.name}']")
    refute has_element?(lv, "ul.sr-only li a[href='/package/#{dependency_a.name}']")

    lv
    |> form("#package-graph-controls-dependencies", %{
      "tab" => "dependencies",
      "version" => "1.0.0"
    })
    |> render_change()

    assert_patch(lv, ~p"/package/#{package.name}?tab=dependencies&version=1.0.0")
    assert has_element?(lv, "select[name='version'] option[selected][value='1.0.0']")
    assert has_element?(lv, "ul.sr-only li a[href='/package/#{dependency_a.name}']")
    refute has_element?(lv, "ul.sr-only li a[href='/package/#{dependency_b.name}']")

    assert has_element?(
             lv,
             "a[role='tab'][href='/package/#{package.name}?tab=dependents&version=1.0.0']"
           )
  end

  test "shows graph empty and error states", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    create_graph_release(scope, package, "1.0.0")

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}?tab=dependencies")
    assert has_element?(lv, "[data-inspector-version]", "1.0.0")
    assert render(lv) =~ "No dependencies found for this release."

    {:ok, dependents_lv, _html} =
      live(conn, ~p"/package/#{package.name}?tab=dependents")

    assert render(dependents_lv) =~ "No dependents found for this release."

    {:ok, bad_version_lv, _html} =
      live(conn, ~p"/package/#{package.name}?tab=dependencies&version=9.9.9")

    assert render(bad_version_lv) =~ "Release not found"
    refute has_element?(bad_version_lv, "#package-graph-stage")

    no_release_package = package_fixture(scope)

    {:ok, no_release_lv, _html} =
      live(conn, ~p"/package/#{no_release_package.name}?tab=dependencies")

    assert render(no_release_lv) =~ "No active releases"
    assert render(no_release_lv) =~ "This package has no active releases to graph."
  end

  test "shows counts on package tabs", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    dependency = package_fixture(scope)
    dependent = package_fixture(scope)
    create_graph_release(scope, dependency, "1.0.0")
    create_graph_release(scope, dependent, "1.0.0", ["#{package.name} >= 1.0.0"])
    create_graph_release(scope, package, "1.0.0", ["#{dependency.name} >= 1.0.0"])

    release_fixture(scope, package,
      version: "2.0.0",
      yanked_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")

    assert has_element?(lv, "#tab-versions .tab-count", "2")
    assert has_element?(lv, "#tab-dependencies .tab-count", "1")
    assert has_element?(lv, "#tab-dependents .tab-count", "1")
  end

  test "tab counts follow the selected graph version", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope)
    dependency_a = package_fixture(scope)
    dependency_b = package_fixture(scope)
    dependent = package_fixture(scope)
    create_graph_release(scope, dependency_a, "1.0.0")
    create_graph_release(scope, dependency_b, "1.0.0")
    create_graph_release(scope, dependent, "1.0.0", ["#{package.name} >= 2.0.0"])

    create_graph_release(scope, package, "1.0.0", [
      "#{dependency_a.name} >= 1.0.0",
      "missing-dep >= 1.0.0"
    ])

    create_graph_release(scope, package, "2.0.0", ["#{dependency_b.name} >= 1.0.0"])

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}?tab=dependencies")

    assert has_element?(lv, "#tab-versions .tab-count", "2")
    assert has_element?(lv, "#tab-dependencies .tab-count", "1")
    assert has_element?(lv, "#tab-dependents .tab-count", "1")

    lv
    |> form("#package-graph-controls-dependencies", %{"version" => "1.0.0"})
    |> render_change()

    assert_patch(lv, ~p"/package/#{package.name}?tab=dependencies&version=1.0.0")
    assert has_element?(lv, "#tab-dependencies .tab-count", "2")
    assert has_element?(lv, "#tab-dependents .tab-count", "0")
  end

  test "tab counts update after yanking the latest release", %{conn: conn} do
    %{conn: conn, user: user} = register_and_log_in_user(%{conn: conn})
    scope = user_scope_fixture(user)
    package = package_fixture(scope)
    create_graph_release(scope, package, "1.0.0", ["dep >= 1.0"])
    latest = create_graph_release(scope, package, "2.0.0", ["dep >= 1.0", "other >= 1.0"])

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}?tab=versions")

    assert has_element?(lv, "#tab-versions .tab-count", "2")
    assert has_element?(lv, "#tab-dependencies .tab-count", "2")
    assert has_element?(lv, "#tab-dependents .tab-count", "0")

    render_click(lv, "yank_release", %{"id" => to_string(latest.id)})
    assert has_element?(lv, "#tab-versions .tab-count", "2")
    assert has_element?(lv, "#tab-dependencies .tab-count", "1")

    render_click(lv, "unyank_release", %{"id" => to_string(latest.id)})
    assert has_element?(lv, "#tab-dependencies .tab-count", "2")
  end

  test "renders ecosystem and similar related packages with shared labels", %{conn: conn} do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "rel-show-pkg"})
    release_fixture(scope, package, metadata: %{"labels" => ["ecosystem:neorg", "notes"]})

    ecosystem = package_fixture(scope, %{name: "rel-show-eco"})

    release_fixture(scope, ecosystem, metadata: %{"labels" => ["ecosystem:neorg", "notes"]})

    similar = package_fixture(scope, %{name: "rel-show-sim"})
    release_fixture(scope, similar, metadata: %{"labels" => ["notes"]})

    unrelated = package_fixture(scope, %{name: "rel-show-other"})
    release_fixture(scope, unrelated, metadata: %{"labels" => ["other"]})

    {:ok, lv, html} = live(conn, ~p"/package/#{package.name}?tab=related")

    assert html =~ "Related Packages"
    assert has_element?(lv, "#tab-related[aria-selected='true']")
    assert has_element?(lv, "#tab-related .tab-count", "2")
    assert has_element?(lv, "#panel-related")

    assert has_element?(
             lv,
             "#panel-related .related-group[aria-labelledby='related-ecosystem-title'] .related-count",
             "Showing 1 package"
           )

    assert has_element?(
             lv,
             "#panel-related .related-group[aria-labelledby='related-similar-title'] .related-count",
             "Showing 1 package"
           )

    ecosystem_card =
      lv |> element("#panel-related a[href='/package/rel-show-eco']") |> render()

    assert ecosystem_card =~ "ecosystem:neorg"
    assert ecosystem_card =~ "ecosystem-label"
    refute ecosystem_card =~ "notes"

    similar_card = lv |> element("#panel-related a[href='/package/rel-show-sim']") |> render()
    assert similar_card =~ "notes"
    refute similar_card =~ "ecosystem:neorg"
    refute similar_card =~ "ecosystem-label"

    refute has_element?(lv, "#panel-related a[href='/package/rel-show-other']")

    labels_html = lv |> element("#package-links") |> render()
    assert labels_html =~ "ecosystem-label"
    assert :binary.match(labels_html, "ecosystem:neorg") < :binary.match(labels_html, "notes")
  end

  test "hides the related tab when there are no matches and falls back to overview", %{
    conn: conn
  } do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "solo-related-pkg"})
    release_fixture(scope, package, metadata: %{"labels" => ["notes"]})

    unlabeled = package_fixture(scope, %{name: "unlabeled-pkg"})
    release_fixture(scope, unlabeled, metadata: %{})

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}")
    refute has_element?(lv, "#tab-related")
    refute has_element?(lv, "#panel-related")

    {:ok, lv, _html} = live(conn, ~p"/package/#{package.name}?tab=related")
    assert has_element?(lv, "#panel-overview")
    refute has_element?(lv, "#panel-related")
    refute has_element?(lv, "#tab-related")

    {:ok, lv, _html} = live(conn, ~p"/package/#{unlabeled.name}")
    refute has_element?(lv, "#tab-related")
  end

  defp create_graph_release(scope, package, version, runtime \\ [], build \\ []) do
    release_fixture(scope, package,
      version: version,
      metadata: %{
        "dependencies" => runtime,
        "build_dependencies" => build
      }
    )
  end
end
