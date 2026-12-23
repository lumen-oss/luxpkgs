defmodule LuxpkgsWeb.AdminLive.PackageTest do
  use LuxpkgsWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Luxpkgs.AccountsFixtures
  import Luxpkgs.AdminFixtures
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Packages.Package
  alias Luxpkgs.Repo

  defp admin_conn(conn, role, verified_at \\ System.os_time(:second)) do
    user = user_fixture()
    admin_fixture(%{user: user, role: role})

    conn
    |> log_in_user(user)
    |> put_session(:admin_totp_verified_at, verified_at)
  end

  test "redirects non-admins", %{conn: conn} do
    user = user_fixture()
    package_fixture(user_scope_fixture(user), %{name: "private_view"})

    conn =
      conn
      |> log_in_user(user)
      |> put_session(:admin_totp_verified_at, System.os_time(:second))

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, ~p"/admin/packages/1")
  end

  test "shows package details and the selected source", %{conn: conn} do
    owner = user_fixture()
    scope = user_scope_fixture(owner)
    package = package_fixture(scope, %{name: "source_demo"})
    release_fixture(scope, package, %{version: "1.0.0", rockspec: "source_demo_content"})

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "source_demo"
    assert html =~ owner.username
    assert html =~ "source_demo_content"
    assert html =~ "source_demo-1.0.0.rockspec"
    assert html =~ "Source"
    assert html =~ ~s(data-line="1")
  end

  test "switches releases from the list", %{conn: conn} do
    owner = user_fixture()
    scope = user_scope_fixture(owner)
    package = package_fixture(scope, %{name: "release_nav"})
    older = release_fixture(scope, package, %{version: "1.0.0", rockspec: "old_source"})
    newer = release_fixture(scope, package, %{version: "2.0.0", rockspec: "new_source"})

    {:ok, lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "new_source"
    refute html =~ "old_source"
    assert has_element?(lv, "button[phx-value-release='#{newer.id}'][aria-current='true']")

    html = lv |> element("button[phx-value-release='#{older.id}']") |> render_click()

    assert html =~ "old_source"
    refute html =~ "new_source"
    assert has_element?(lv, "button[phx-value-release='#{older.id}'][aria-current='true']")
  end

  test "shows the selected release metadata under the title", %{conn: conn} do
    owner = user_fixture()
    scope = user_scope_fixture(owner)
    package = package_fixture(scope, %{name: "metadata_demo"})

    release_fixture(scope, package, %{
      version: "1.0.0",
      metadata: %{
        "license" => "MIT",
        "lua" => ">= 5.1",
        "platforms" => ["linux", "!windows", "macosx"],
        "build_type" => "builtin"
      }
    })

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "MIT"
    assert html =~ "Lua"
    assert html =~ "&gt;= 5.1"
    assert html =~ "Linux, macOS"
    refute html =~ "windows"
    refute html =~ "builtin build"
  end

  test "escapes HTML in the source", %{conn: conn} do
    owner = user_fixture()
    scope = user_scope_fixture(owner)
    package = package_fixture(scope, %{name: "escaped_source"})

    release_fixture(scope, package, %{
      version: "1.0.0",
      rockspec: ~s|local x = "<script>alert(1)</script>"|
    })

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    assert html =~ ~s(class="language-lua")
    refute html =~ "<script>alert(1)</script>"
  end

  test "keeps the details panel usable when the source is missing", %{conn: conn} do
    owner = user_fixture()
    scope = user_scope_fixture(owner)
    package = package_fixture(scope, %{name: "missing_source"})
    release = release_fixture(scope, package, %{version: "1.0.0", rockspec: "gone"})

    Application.get_env(:luxpkgs, :rockspec_storage)
    |> Path.join(release.rockspec_path)
    |> File.rm!()

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "missing_source"
    assert html =~ "The source file is missing."
    assert html =~ "Releases"
  end

  test "flags an oversized stored source and audits it", %{conn: conn} do
    owner = user_fixture()
    scope = user_scope_fixture(owner)
    package = package_fixture(scope, %{name: "oversized_source"})
    release = release_fixture(scope, package, %{version: "1.0.0", rockspec: "small"})

    path = Path.join(Application.get_env(:luxpkgs, :rockspec_storage), release.rockspec_path)
    File.write!(path, String.duplicate("a", 2_097_153))
    on_exit(fn -> File.rm(path) end)

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "The source file is larger than 2 MB."

    assert [event] =
             Luxpkgs.Audit.Event
             |> Repo.all()
             |> Enum.filter(
               &(&1.action == "package.source_oversized" and &1.target_id == package.id)
             )

    assert event.target_label == "oversized_source"
    assert event.metadata["path"] == release.rockspec_path
    assert event.metadata["to"] == "hidden"
    assert Repo.get!(Package, package.id).status == :hidden
    assert html =~ "hidden"
  end

  test "shows a message for packages without releases", %{conn: conn} do
    owner = user_fixture()
    package = package_fixture(user_scope_fixture(owner), %{name: "no_releases"})

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "This package has no releases."
  end

  test "moderators can view hidden packages and unhide them", %{conn: conn} do
    owner = user_fixture()
    package = package_fixture(user_scope_fixture(owner), %{name: "hidden_view"})
    package |> Ecto.Changeset.change(status: :hidden) |> Repo.update!()

    {:ok, lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    assert html =~ "hidden_view"
    assert html =~ "hidden"

    lv
    |> element("button[phx-value-action='unhide']")
    |> render_click()

    assert Repo.get!(Package, package.id).status == :active
  end

  test "admins can remove and restore packages from the detail view", %{conn: conn} do
    owner = user_fixture()
    package = package_fixture(user_scope_fixture(owner), %{name: "remove_view"})

    {:ok, lv, _html} = live(admin_conn(conn, :admin), ~p"/admin/packages/#{package.id}")

    lv
    |> element("button[phx-value-action='remove']")
    |> render_click()

    assert Repo.get!(Package, package.id).status == :removed
    assert has_element?(lv, "button[phx-value-action='restore']")

    lv
    |> element("button[phx-value-action='restore']")
    |> render_click()

    assert Repo.get!(Package, package.id).status == :active
  end

  test "moderators do not see remove or restore actions in the detail view", %{conn: conn} do
    owner = user_fixture()
    package = package_fixture(user_scope_fixture(owner), %{name: "mod_remove_view"})
    removed = package_fixture(user_scope_fixture(owner), %{name: "mod_restore_view"})
    removed |> Ecto.Changeset.change(status: :removed) |> Repo.update!()

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{package.id}")

    refute html =~ ~s(phx-value-action="remove")

    {:ok, _lv, html} = live(admin_conn(conn, :moderator), ~p"/admin/packages/#{removed.id}")

    refute html =~ ~s(phx-value-action="restore")
  end

  test "removing from the detail view requires recent TOTP verification", %{conn: conn} do
    owner = user_fixture()
    package = package_fixture(user_scope_fixture(owner), %{name: "fresh_remove_view"})
    conn = admin_conn(conn, :admin, System.os_time(:second) - 601)

    {:ok, lv, _html} = live(conn, ~p"/admin/packages/#{package.id}")

    assert {:error, {:redirect, %{to: "/admin/verify"}}} =
             lv
             |> element("button[phx-value-action='remove']")
             |> render_click()

    assert Repo.get!(Package, package.id).status == :active
  end

  test "admins can feature packages from the detail view", %{conn: conn} do
    owner = user_fixture()
    package = package_fixture(user_scope_fixture(owner), %{name: "feature_view"})

    {:ok, lv, _html} = live(admin_conn(conn, :admin), ~p"/admin/packages/#{package.id}")

    lv
    |> element("button[phx-value-action='feature']")
    |> render_click()

    assert Repo.get!(Package, package.id).featured_at
  end

  test "shows the transfer panel only for packages left by a deleted account", %{conn: conn} do
    owner = user_fixture()
    owned = package_fixture(user_scope_fixture(owner), %{name: "owned_view"})
    orphaned = deleted_owner_package_fixture(%{name: "orphaned_view"})
    conn = admin_conn(conn, :admin)

    {:ok, lv, _html} = live(conn, ~p"/admin/packages/#{owned.id}")
    refute has_element?(lv, "#transfer-package")

    {:ok, lv, _html} = live(conn, ~p"/admin/packages/#{orphaned.id}")
    assert has_element?(lv, "#transfer-package")
    assert has_element?(lv, "#transfer-package-form")
  end

  test "searches for a user and transfers the package", %{conn: conn} do
    orphaned = deleted_owner_package_fixture(%{name: "transfer_view"})
    new_owner = user_fixture()

    {:ok, lv, _html} = live(admin_conn(conn, :admin), ~p"/admin/packages/#{orphaned.id}")

    html =
      lv
      |> element("form#transfer-package-form")
      |> render_change(%{"owner_search" => new_owner.username})

    assert html =~ new_owner.email
    assert has_element?(lv, "#owner-option-#{new_owner.id}")

    html =
      lv
      |> element("form#transfer-package-form")
      |> render_submit(%{"owner_id" => to_string(new_owner.id)})

    assert html =~ "Ownership transferred"
    assert html =~ "The package now belongs to #{new_owner.username}."
    assert Repo.get!(Package, orphaned.id).user_id == new_owner.id
    refute has_element?(lv, "#transfer-package")

    assert [event] =
             Luxpkgs.Audit.list_events(target_type: "package", target_id: orphaned.id)

    assert event.action == "package.transferred"
    assert event.metadata["to_id"] == new_owner.id
  end

  test "shows an empty state when no active user matches", %{conn: conn} do
    orphaned = deleted_owner_package_fixture(%{name: "no_match_view"})

    {:ok, lv, _html} = live(admin_conn(conn, :admin), ~p"/admin/packages/#{orphaned.id}")

    html =
      lv
      |> element("form#transfer-package-form")
      |> render_change(%{
        "owner_search" => "nobody_matches_#{System.unique_integer([:positive])}"
      })

    assert html =~ "No active users found."
  end

  test "transferring requires recent TOTP verification", %{conn: conn} do
    orphaned = deleted_owner_package_fixture(%{name: "fresh_transfer_view"})
    new_owner = user_fixture()
    conn = admin_conn(conn, :admin, System.os_time(:second) - 601)

    {:ok, lv, _html} = live(conn, ~p"/admin/packages/#{orphaned.id}")

    assert {:error, {:redirect, %{to: "/admin/verify"}}} =
             lv
             |> element("form#transfer-package-form")
             |> render_submit(%{"owner_id" => to_string(new_owner.id)})

    assert Repo.get!(Package, orphaned.id).user_id == Luxpkgs.Accounts.deleted_user().id
  end
end
