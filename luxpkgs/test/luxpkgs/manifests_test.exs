defmodule Luxpkgs.ManifestsTest do
  use Luxpkgs.DataCase, async: false

  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.Manifests
  alias Luxpkgs.Packages.Package
  alias Luxpkgs.Packages.Release

  setup do
    Manifests.reset()
    on_exit(fn -> Manifests.reset() end)
    :ok
  end

  test "builds stable JSON, Lua, and zip manifests with rockspec entries" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "demo-pkg"})

    release_fixture(scope, package, version: "1.0.0-1")
    release_fixture(scope, package, version: "1.1.0-1")
    release_fixture(scope, package, version: "2.0.0-1", yanked_at: ~U[2026-01-01 00:00:00Z])

    hidden = package_fixture(scope, %{name: "hidden-pkg"})
    hidden |> Ecto.Changeset.change(status: :hidden) |> Repo.update!()
    release_fixture(scope, hidden, version: "1.0.0-1")

    removed = package_fixture(scope, %{name: "removed-pkg"})
    removed |> Ecto.Changeset.change(status: :removed) |> Repo.update!()
    release_fixture(scope, removed, version: "1.0.0-1")

    for version <- ["scm-1", "dev-1", "git-1", "cvs-1", "svn-1", "SCM-2"] do
      release_fixture(scope, package, version: version)
    end

    json = fetch!("manifest.json")
    assert json.content_type == "application/json"
    assert json.last_modified == fetch!("manifest").last_modified

    assert {:ok, decoded} = Jason.decode(json.body)

    assert decoded == %{
             "commands" => %{},
             "modules" => %{},
             "repository" => %{
               "demo-pkg" => %{
                 "1.0.0-1" => [%{"arch" => "rockspec"}],
                 "1.1.0-1" => [%{"arch" => "rockspec"}]
               }
             }
           }

    assert json.body =~ ~s("commands":{})
    assert json.body =~ ~s("modules":{})

    lua = fetch!("manifest")
    assert lua.content_type == "text/x-lua"

    assert lua.body == """
           commands = {}
           modules = {}
           repository = {
              ["demo-pkg"] = {
                 ["1.0.0-1"] = {
                    {
                       arch = "rockspec"
                    }
                 },
                 ["1.1.0-1"] = {
                    {
                       arch = "rockspec"
                    }
                 }
              }
           }
           """

    zip = fetch!("manifest.zip")
    assert zip.content_type == "application/zip"
    assert zip.last_modified == lua.last_modified
    assert {:ok, [{~c"manifest", unzipped}]} = :zip.unzip(zip.body, [:memory])
    assert unzipped == lua.body

    assert {:ok, %{content_type: "application/json"}} = Manifests.get("manifest-5.4.json")
    assert {:ok, %{content_type: "text/x-lua"}} = Manifests.get("manifest-5.4")
    assert {:ok, %{content_type: "application/zip"}} = Manifests.get("manifest-5.4.zip")
    assert Manifests.get("manifest-6.0.json") == :error
  end

  test "builds dev manifests with only dev versions" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "channel-pkg"})

    release_fixture(scope, package, version: "1.0.0-1")

    release_fixture(scope, package,
      version: "scm-1",
      metadata: %{"lua" => ">= 5.1"}
    )

    release_fixture(scope, package,
      version: "dev-2",
      metadata: %{"dependencies" => ["lua >= 5.4"]}
    )

    hidden = package_fixture(scope, %{name: "hidden-dev-pkg"})
    hidden |> Ecto.Changeset.change(status: :hidden) |> Repo.update!()
    release_fixture(scope, hidden, version: "git-1")

    assert versions(:dev, "manifest.json", "channel-pkg") == ["dev-2", "scm-1"]
    assert versions(:dev, "manifest-5.1.json", "channel-pkg") == ["scm-1"]
    assert versions(:dev, "manifest-5.4.json", "channel-pkg") == ["dev-2", "scm-1"]
    assert versions(:dev, "manifest.json", "hidden-dev-pkg") == []
    assert versions(:stable, "manifest.json", "channel-pkg") == ["1.0.0-1"]

    dev_lua = fetch!(:dev, "manifest-5.1")
    assert dev_lua.content_type == "text/x-lua"
    assert dev_lua.body =~ ~s(["scm-1"])
    refute dev_lua.body =~ ~s(["dev-2"])

    dev_zip = fetch!(:dev, "manifest-5.1.zip")
    assert {:ok, [{~c"manifest-5.1", unzipped}]} = :zip.unzip(dev_zip.body, [:memory])
    assert unzipped == dev_lua.body
    assert dev_zip.last_modified == dev_lua.last_modified
    assert Manifests.get(:dev, "manifest-6.0.json") == :error
  end

  test "tracks Last-Modified separately for stable and dev channels" do
    scope = user_scope_fixture()
    stable_package = package_fixture(scope, %{name: "stable-time-pkg"})
    stable_release = release_fixture(scope, stable_package, version: "1.0.0-1")
    dev_package = package_fixture(scope, %{name: "dev-time-pkg"})
    dev_release = release_fixture(scope, dev_package, version: "scm-1")

    stable_time = ~U[2026-01-01 12:00:00Z]
    dev_time = ~U[2026-01-01 13:00:00Z]

    set_package_updated_at(stable_package.id, stable_time)
    set_release_updated_at(stable_release.id, stable_time)
    set_package_updated_at(dev_package.id, dev_time)
    set_release_updated_at(dev_release.id, dev_time)

    assert fetch!(:stable, "manifest.json").last_modified == stable_time
    assert fetch!(:dev, "manifest.json").last_modified == dev_time

    dev_changed = ~U[2026-01-01 13:05:00Z]
    set_release_updated_at(dev_release.id, dev_changed)
    Manifests.rebuild()

    assert fetch!(:stable, "manifest.json").last_modified == stable_time
    assert fetch!(:dev, "manifest.json").last_modified == dev_changed

    stable_changed = ~U[2026-01-01 12:05:00Z]
    set_release_updated_at(stable_release.id, stable_changed)
    Manifests.rebuild()

    assert fetch!(:stable, "manifest.json").last_modified == stable_changed
    assert fetch!(:dev, "manifest.json").last_modified == dev_changed
  end

  test "renders empty manifests" do
    json = fetch!("manifest.json")
    assert Jason.decode!(json.body) == %{"commands" => %{}, "modules" => %{}, "repository" => %{}}

    lua = fetch!("manifest")
    assert lua.body == "commands = {}\nmodules = {}\nrepository = {}\n"
    assert {:ok, [{~c"manifest", unzipped}]} = :zip.unzip(fetch!("manifest.zip").body, [:memory])
    assert unzipped == lua.body
  end

  test "filters Lua-versioned manifests by the first lua dependency" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "lua-pkg"})

    release_fixture(scope, package, version: "1.0.0-1")

    release_fixture(scope, package,
      version: "2.0.0-1",
      metadata: %{"dependencies" => ["lua >= 5.4", "foo >= 1.0"]}
    )

    release_fixture(scope, package,
      version: "3.0.0-1",
      metadata: %{"lua" => ">= 5.2, < 5.5"}
    )

    release_fixture(scope, package,
      version: "4.0.0-1",
      metadata: %{"dependencies" => ["lua >= 5.1", "lua >= 5.4"]}
    )

    release_fixture(scope, package,
      version: "5.0.0-1",
      metadata: %{"dependencies" => ["foo >= 1.0", "lua >= 5.3"]}
    )

    assert versions("manifest.json", "lua-pkg") == [
             "1.0.0-1",
             "2.0.0-1",
             "3.0.0-1",
             "4.0.0-1",
             "5.0.0-1"
           ]

    assert versions("manifest-5.1.json", "lua-pkg") == ["1.0.0-1", "4.0.0-1"]
    assert versions("manifest-5.2.json", "lua-pkg") == ["1.0.0-1", "3.0.0-1", "4.0.0-1"]

    assert versions("manifest-5.4.json", "lua-pkg") == [
             "1.0.0-1",
             "2.0.0-1",
             "3.0.0-1",
             "4.0.0-1",
             "5.0.0-1"
           ]

    assert versions("manifest-5.5.json", "lua-pkg") == [
             "1.0.0-1",
             "2.0.0-1",
             "4.0.0-1",
             "5.0.0-1"
           ]

    lua = fetch!("manifest-5.1")
    assert lua.body =~ ~s(["1.0.0-1"])
    assert lua.body =~ ~s(["4.0.0-1"])
    refute lua.body =~ ~s(["2.0.0-1"])
  end

  test "tracks Last-Modified and bumps it for changes in the same second" do
    scope = user_scope_fixture()
    package = package_fixture(scope, %{name: "timestamp-pkg"})
    release = release_fixture(scope, package, version: "1.0.0-1")
    earlier = ~U[2026-01-01 12:00:00Z]

    Repo.update_all(Package, set: [updated_at: earlier])
    Repo.update_all(Release, set: [updated_at: earlier])

    assert fetch!("manifest.json").last_modified == earlier

    Manifests.rebuild()
    assert fetch!("manifest.json").last_modified == earlier

    second = release_fixture(scope, package, version: "2.0.0-1")
    Repo.update_all(from(r in Release, where: r.id == ^second.id), set: [updated_at: earlier])
    Manifests.rebuild()
    assert fetch!("manifest.json").last_modified == DateTime.add(earlier, 1, :second)

    third = release_fixture(scope, package, version: "3.0.0-1")
    later = ~U[2026-01-01 12:01:00Z]
    Repo.update_all(from(r in Release, where: r.id == ^third.id), set: [updated_at: later])
    Manifests.rebuild()
    assert fetch!("manifest.json").last_modified == later
    assert release.version == "1.0.0-1"

    package
    |> Ecto.Changeset.change(status: :hidden, updated_at: ~U[2026-01-01 12:02:00Z])
    |> Repo.update!()

    Manifests.rebuild()
    assert fetch!("manifest.json").last_modified == ~U[2026-01-01 12:02:00Z]
    assert versions("manifest.json", "timestamp-pkg") == []

    Manifests.reset()
    assert {:ok, %{last_modified: ~U[2026-01-01 12:02:00Z]}} = Manifests.get("manifest.json")
  end

  defp fetch!(filename), do: fetch!(:stable, filename)

  defp fetch!(channel, filename) do
    assert {:ok, entry} = Manifests.get(channel, filename)
    entry
  end

  defp versions(filename, package), do: versions(:stable, filename, package)

  defp versions(channel, filename, package) do
    assert {:ok, %{body: body}} = Manifests.get(channel, filename)

    body
    |> Jason.decode!()
    |> Map.fetch!("repository")
    |> Map.get(package, %{})
    |> Map.keys()
    |> Enum.sort()
  end

  defp set_package_updated_at(id, timestamp) do
    Repo.update_all(from(p in Package, where: p.id == ^id), set: [updated_at: timestamp])
  end

  defp set_release_updated_at(id, timestamp) do
    Repo.update_all(from(r in Release, where: r.id == ^id), set: [updated_at: timestamp])
  end
end
