defmodule Luxpkgs.PackagesTest do
  use Luxpkgs.DataCase

  alias Luxpkgs.Packages

  describe "packages" do
    alias Luxpkgs.Packages.Package

    import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
    import Luxpkgs.PackagesFixtures

    test "create_package/2 with valid data creates a package" do
      scope = user_scope_fixture()
      valid_attrs = %{"name" => "my-pkg", "summary" => "A package", "description" => "Details"}

      assert {:ok, %Package{} = package} = Packages.create_package(scope, valid_attrs)
      assert package.name == "my-pkg"
      assert package.summary == "A package"
      assert package.user_id == scope.user.id

      assert [event] = Luxpkgs.Audit.list_events()
      assert event.action == "package.created"
      assert event.actor_label == scope.user.username
      assert event.target_type == "package"
      assert event.target_id == package.id
      assert event.target_label == "my-pkg"
      assert event.metadata == %{"status" => "active"}
    end

    test "create_package/2 with invalid data returns error changeset" do
      scope = user_scope_fixture()
      assert {:error, %Ecto.Changeset{}} = Packages.create_package(scope, %{"name" => nil})
    end

    test "get_package!/1 returns the package by name" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      assert Packages.get_package!(package.name).id == package.id
    end

    test "get_package!/1 raises for unknown name" do
      assert_raise Ecto.NoResultsError, fn -> Packages.get_package!("nonexistent") end
    end

    test "get_package/1 returns the package by name" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      assert Packages.get_package(package.name).id == package.id
    end

    test "get_package/1 returns nil for unknown name" do
      refute Packages.get_package("nonexistent")
    end

    test "get_package_by_id!/1 returns the package" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      assert Packages.get_package_by_id!(package.id).id == package.id
    end

    test "get_package_by_id/1 returns nil for unknown id" do
      refute Packages.get_package_by_id(-1)
    end

    test "update_package/3 with valid data updates the package" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      update_attrs = %{summary: "Updated summary", description: "Updated description"}

      assert {:ok, %Package{} = package} = Packages.update_package(scope, package, update_attrs)
      assert package.summary == "Updated summary"
      assert package.description == "Updated description"

      assert [event] = Luxpkgs.Audit.list_events()
      assert event.action == "package.updated"
      assert event.metadata == %{"changed" => "description, summary"}
      refute inspect(event.metadata) =~ "Updated summary"
      refute inspect(event.metadata) =~ "Updated description"
    end

    test "update_package/3 with no changes does not record an audit event" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      assert {:ok, %Package{}} =
               Packages.update_package(scope, package, %{
                 summary: package.summary,
                 description: package.description
               })

      assert Luxpkgs.Audit.list_events() == []
    end

    test "update_package/3 with invalid scope returns error" do
      scope = user_scope_fixture()
      other_scope = user_scope_fixture()
      package = package_fixture(scope)

      assert {:error, :insufficient_permissions} =
               Packages.update_package(other_scope, package, %{summary: "X", description: "Y"})
    end

    test "change_package/3 returns a package changeset" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      assert %Ecto.Changeset{} = Packages.change_package(scope, package, %{})
    end

    test "list_packages_paginated/1 returns paginated results" do
      scope = user_scope_fixture()
      package_fixture(scope)
      package_fixture(scope)

      assert {:ok, {packages, meta}} = Packages.list_packages_paginated(%{})
      assert length(packages) == 2
      assert meta.total_count == 2
    end

    test "list_packages_paginated/1 sorts by downloads and excludes hidden packages" do
      scope = user_scope_fixture()
      low = package_fixture(scope, %{name: "low_package"})
      high = package_fixture(scope, %{name: "high_package"})
      mid = package_fixture(scope, %{name: "mid_package"})
      hidden = package_fixture(scope, %{name: "hidden_package"}) |> set_status!(:hidden)

      for {package, count} <- [{low, 1}, {high, 5}, {mid, 3}, {hidden, 9}] do
        release = release_fixture(scope, package)
        for _ <- 1..count, do: Packages.increment_release_download_count(release)
      end

      assert {:ok, {packages, meta}} = Packages.list_packages_paginated(%{order_by: [:downloads]})

      assert Enum.map(packages, & &1.name) == [
               "high_package",
               "mid_package",
               "low_package"
             ]

      assert meta.total_count == 3
      assert meta.page_size == 10
      assert meta.total_pages == 1
    end

    test "list_packages_paginated/1 searches descriptions with default and download sorting" do
      scope = user_scope_fixture()

      match =
        package_fixture(scope, %{
          name: "described_pkg",
          summary: "Plain",
          description: "Has zanzibarterm inside"
        })

      package_fixture(scope, %{
        name: "plain_pkg",
        summary: "Plain",
        description: "Nothing special"
      })

      filters = [%{field: :search, op: :ilike, value: "zanzibarterm"}]

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {[package], meta}} =
                 Packages.list_packages_paginated(%{order_by: order_by, filters: filters})

        assert package.id == match.id
        assert meta.total_count == 1
      end
    end

    test "list_packages_paginated/1 keeps pagination totals for description searches" do
      scope = user_scope_fixture()

      for i <- 1..13 do
        package_fixture(scope, %{
          name: "desc_page_#{i}",
          summary: "Plain",
          description: "Contains paginationterm in the description"
        })
      end

      package_fixture(scope, %{name: "desc_page_other", summary: "Plain", description: "No match"})

      filters = [%{field: :search, op: :ilike, value: "paginationterm"}]

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {first_page, meta}} =
                 Packages.list_packages_paginated(%{order_by: order_by, filters: filters})

        assert length(first_page) == 10
        assert meta.total_count == 13
        assert meta.total_pages == 2

        assert {:ok, {second_page, second_meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: filters,
                   page: 2
                 })

        assert length(second_page) == 3
        assert second_meta.total_count == 13
      end
    end

    test "list_packages_paginated/1 filters by author with both sort paths and search" do
      alice = user_scope_fixture()
      bob = user_scope_fixture()

      matching =
        package_fixture(alice, %{
          name: "author_match",
          summary: "needle",
          description: "Plain"
        })

      plain =
        package_fixture(alice, %{
          name: "author_plain",
          summary: "haystack",
          description: "Plain"
        })

      package_fixture(bob, %{name: "other_author_match", summary: "needle", description: "Plain"})
      author_filter = %{field: :author, op: :==, value: alice.user.username}

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {found, meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [author_filter]
                 })

        assert Enum.sort(Enum.map(found, & &1.id)) == Enum.sort([matching.id, plain.id])
        assert meta.total_count == 2
      end

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {[found], meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [author_filter, %{field: :search, op: :ilike, value: "needle"}]
                 })

        assert found.id == matching.id
        assert meta.total_count == 1
      end
    end

    test "list_packages_paginated/1 keeps pagination totals with an author filter" do
      alice = user_scope_fixture()
      bob = user_scope_fixture()

      for i <- 1..13 do
        package_fixture(alice, %{name: "author_page_#{i}"})
      end

      package_fixture(bob, %{name: "other_author_page"})
      author_filter = %{field: :author, op: :==, value: alice.user.username}

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {first_page, meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [author_filter]
                 })

        assert length(first_page) == 10
        assert meta.total_count == 13
        assert meta.total_pages == 2

        assert {:ok, {second_page, second_meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [author_filter],
                   page: 2
                 })

        assert length(second_page) == 3
        assert second_meta.total_count == 13
      end
    end

    test "list_packages_paginated/1 filters by label with both sort paths and search" do
      alice = user_scope_fixture()
      bob = user_scope_fixture()

      both =
        package_fixture(alice, %{name: "label_both_pkg", summary: "needle"})

      release_fixture(alice, both, metadata: %{"labels" => ["Web Framework", "Lua"]})

      web_only = package_fixture(bob, %{name: "label_web_pkg", summary: "haystack"})

      release_fixture(bob, web_only, metadata: %{"labels" => ["Web Framework"]})

      lua_only = package_fixture(bob, %{name: "label_lua_pkg", summary: "needle"})
      release_fixture(bob, lua_only, metadata: %{"labels" => ["Lua"]})

      package_fixture(alice, %{name: "label_none_pkg"})

      web_filter = %{field: :label, op: :==, value: "web-framework"}
      lua_filter = %{field: :label, op: :==, value: "lua"}

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {found, meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [web_filter]
                 })

        assert Enum.sort(Enum.map(found, & &1.id)) == Enum.sort([both.id, web_only.id])
        assert meta.total_count == 2

        assert {:ok, {[only_both], single_meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [web_filter, lua_filter]
                 })

        assert only_both.id == both.id
        assert single_meta.total_count == 1

        assert {:ok, {[combined], combined_meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [
                     web_filter,
                     %{field: :author, op: :==, value: alice.user.username},
                     %{field: :search, op: :ilike, value: "needle"}
                   ]
                 })

        assert combined.id == both.id
        assert combined_meta.total_count == 1
      end
    end

    test "list_packages_paginated/1 keeps pagination totals with a label filter" do
      scope = user_scope_fixture()

      for i <- 1..13 do
        package = package_fixture(scope, %{name: "label_page_#{i}"})
        release_fixture(scope, package, metadata: %{"labels" => ["Paged", "Other"]})
      end

      other = package_fixture(scope, %{name: "other_label_page"})
      release_fixture(scope, other, metadata: %{"labels" => ["Other"]})
      label_filter = %{field: :label, op: :==, value: "paged"}

      for order_by <- [[:inserted_at], [:downloads]] do
        assert {:ok, {first_page, meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [label_filter]
                 })

        assert length(first_page) == 10
        assert meta.total_count == 13
        assert meta.total_pages == 2

        assert {:ok, {second_page, second_meta}} =
                 Packages.list_packages_paginated(%{
                   order_by: order_by,
                   filters: [label_filter],
                   page: 2
                 })

        assert length(second_page) == 3
        assert second_meta.total_count == 13
      end
    end
  end

  describe "releases" do
    import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
    import Luxpkgs.PackagesFixtures

    test "list_releases/1 returns all releases for a package" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      release = release_fixture(scope, package)

      releases = Packages.list_releases(package)
      assert length(releases) == 1
      assert hd(releases).id == release.id
    end

    test "get_release!/1 returns the release" do
      scope = user_scope_fixture()
      release = release_fixture(scope)

      assert Packages.get_release!(release.id).id == release.id
    end

    test "get_release!/1 raises for unknown id" do
      assert_raise Ecto.NoResultsError, fn -> Packages.get_release!(-1) end
    end

    test "get_release/1 returns the release" do
      scope = user_scope_fixture()
      release = release_fixture(scope)

      assert Packages.get_release(release.id).id == release.id
    end

    test "get_release/1 returns nil for unknown id" do
      refute Packages.get_release(-1)
    end

    test "yank_release/2 marks a release and unyank_release/2 clears it" do
      scope = user_scope_fixture()
      release = release_fixture(scope)

      assert {:ok, yanked} = Packages.yank_release(scope, release)
      assert yanked.yanked_at
      assert Repo.get!(Luxpkgs.Packages.Release, release.id).yanked_at
      assert Enum.any?(Repo.all(Luxpkgs.Audit.Event), &(&1.action == "release.yanked"))

      assert {:ok, unyanked} = Packages.unyank_release(scope, yanked)
      refute unyanked.yanked_at
      assert Enum.any?(Repo.all(Luxpkgs.Audit.Event), &(&1.action == "release.unyanked"))
    end

    test "yank_release/2 rejects non-owners" do
      scope = user_scope_fixture()
      other_scope = user_scope_fixture()
      release = release_fixture(scope)

      assert {:error, :insufficient_permissions} = Packages.yank_release(other_scope, release)
      refute Repo.get!(Luxpkgs.Packages.Release, release.id).yanked_at
    end

    test "latest_release/1 skips yanked releases" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      release = release_fixture(scope, package, version: "1.0.0")

      release_fixture(scope, package,
        version: "2.0.0",
        yanked_at: DateTime.utc_now() |> DateTime.truncate(:second)
      )

      package = Packages.get_package!(package.name)
      assert Packages.latest_version(package) == "1.0.0"
      assert Packages.latest_release(package).version == Version.parse!("1.0.0")
      assert Packages.latest_release_date(package) == release.inserted_at
    end

    test "yanked releases stay available by exact version" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      release = release_fixture(scope, package, version: "1.0.0")

      assert {:ok, _yanked} = Packages.yank_release(scope, release)

      package = Packages.get_package!(package.name)

      assert Packages.get_release_by_package_and_version(package, "1.0.0").id == release.id
    end
  end

  describe "package labels" do
    import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
    import Luxpkgs.PackagesFixtures

    test "stores normalized labels from the latest release" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      release_fixture(scope, package,
        version: "1.0.0",
        metadata: %{"labels" => [" Web Framework ", "web_framework", "JSON API"]}
      )

      assert label_names(package) == ["JSON API", "Web Framework"]
    end

    test "newer release replaces labels" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      release_fixture(scope, package,
        version: "1.0.0",
        metadata: %{"labels" => ["Web Framework"]}
      )

      release_fixture(scope, package,
        version: "2.0.0",
        metadata: %{"labels" => ["Database"]}
      )

      assert label_names(package) == ["Database"]
    end

    test "yanking latest release falls back to previous labels and unyanking restores them" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      release_fixture(scope, package,
        version: "1.0.0",
        metadata: %{"labels" => ["Web Framework"]}
      )

      latest =
        release_fixture(scope, package,
          version: "2.0.0",
          metadata: %{"labels" => ["Database"]}
        )

      assert label_names(package) == ["Database"]

      assert {:ok, yanked} = Packages.yank_release(scope, latest)
      assert label_names(package) == ["Web Framework"]

      assert {:ok, _unyanked} = Packages.unyank_release(scope, yanked)
      assert label_names(package) == ["Database"]
    end

    test "release without labels clears stored labels" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      release_fixture(scope, package,
        version: "1.0.0",
        metadata: %{"labels" => ["Web Framework"]}
      )

      release_fixture(scope, package, version: "2.0.0", metadata: %{})

      assert label_names(package) == []
    end

    test "syncs ecosystem label kinds and updates existing labels" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      release_fixture(scope, package,
        metadata: %{"labels" => ["ecosystem:neorg", "notes", "ecosystem:"]}
      )

      labels =
        package
        |> Luxpkgs.Repo.preload(:labels)
        |> Map.fetch!(:labels)
        |> Map.new(&{&1.slug, &1})

      assert %{kind: :ecosystem, name: "ecosystem:neorg"} = labels["ecosystem-neorg"]
      assert %{kind: :generic, name: "notes"} = labels["notes"]
      assert map_size(labels) == 2

      Luxpkgs.Repo.update_all(
        Ecto.Query.from(l in Luxpkgs.Packages.Label, where: l.slug == "ecosystem-neorg"),
        set: [kind: :generic]
      )

      {:ok, _labels} = Packages.sync_package_labels(package)

      assert Luxpkgs.Repo.get_by!(Luxpkgs.Packages.Label, slug: "ecosystem-neorg").kind ==
               :ecosystem
    end

    test "filters packages by ecosystem label slug" do
      scope = user_scope_fixture()
      ecosystem = package_fixture(scope, %{name: "ecosystem_pkg"})
      generic = package_fixture(scope, %{name: "generic_pkg"})

      release_fixture(scope, ecosystem, metadata: %{"labels" => ["ecosystem:neorg"]})
      release_fixture(scope, generic, metadata: %{"labels" => ["neorg"]})

      assert {:ok, {packages, meta}} =
               Packages.list_packages_paginated(%{
                 filters: [%{field: :label, op: :==, value: "ecosystem-neorg"}]
               })

      assert Enum.map(packages, & &1.id) == [ecosystem.id]
      assert meta.total_count == 1
    end

    test "related_packages/1 ranks by shared label count and name and separates kinds" do
      scope = user_scope_fixture()
      current = package_fixture(scope, %{name: "rel-current"})

      release_fixture(scope, current,
        metadata: %{
          "labels" => ["ecosystem:neorg", "ecosystem:luasql", "Web", "Notes"]
        }
      )

      eco_both_b = package_fixture(scope, %{name: "rel-eco-both-b"})

      release_fixture(scope, eco_both_b,
        metadata: %{"labels" => ["ecosystem:neorg", "ecosystem:luasql"]}
      )

      eco_both_a = package_fixture(scope, %{name: "rel-eco-both-a"})

      release_fixture(scope, eco_both_a,
        metadata: %{"labels" => ["ecosystem:luasql", "ecosystem:neorg", "Other"]}
      )

      eco_one = package_fixture(scope, %{name: "rel-eco-one"})

      release_fixture(scope, eco_one, metadata: %{"labels" => ["ecosystem:neorg", "Web"]})

      eco_none = package_fixture(scope, %{name: "rel-eco-none"})
      release_fixture(scope, eco_none, metadata: %{"labels" => ["ecosystem:other"]})

      overlap = package_fixture(scope, %{name: "rel-overlap"})

      release_fixture(scope, overlap,
        metadata: %{"labels" => ["ecosystem:neorg", "Web", "Notes"]}
      )

      eco_hidden = package_fixture(scope, %{name: "rel-eco-hidden"})

      release_fixture(scope, eco_hidden,
        metadata: %{"labels" => ["ecosystem:neorg", "ecosystem:luasql"]}
      )

      set_status!(eco_hidden, :hidden)

      sim_two_b = package_fixture(scope, %{name: "rel-sim-two-b"})
      release_fixture(scope, sim_two_b, metadata: %{"labels" => ["Web", "Notes"]})

      sim_two_a = package_fixture(scope, %{name: "rel-sim-two-a"})

      release_fixture(scope, sim_two_a, metadata: %{"labels" => ["Notes", "Web", "Other"]})

      sim_one = package_fixture(scope, %{name: "rel-sim-one"})
      release_fixture(scope, sim_one, metadata: %{"labels" => ["Web"]})

      sim_hidden = package_fixture(scope, %{name: "rel-sim-hidden"})
      release_fixture(scope, sim_hidden, metadata: %{"labels" => ["Web", "Notes"]})
      set_status!(sim_hidden, :hidden)

      related = Packages.related_packages(current)

      assert Enum.map(related.ecosystem, & &1.name) == [
               "rel-eco-both-a",
               "rel-eco-both-b",
               "rel-eco-one",
               "rel-overlap"
             ]

      assert Enum.map(related.similar, & &1.name) == [
               "rel-sim-two-a",
               "rel-sim-two-b",
               "rel-sim-one"
             ]

      refute Enum.any?(related.ecosystem, &(&1.id == eco_hidden.id))
      refute Enum.any?(related.similar, &(&1.id == sim_hidden.id))
      refute Enum.any?(related.similar, &(&1.id == overlap.id))
      refute Enum.any?(related.similar, &(&1.id == eco_one.id))

      shared_eco = Enum.find(related.ecosystem, &(&1.id == eco_both_a.id))

      assert Enum.map(shared_eco.labels, & &1.name) |> Enum.sort() ==
               ["ecosystem:luasql", "ecosystem:neorg"]

      shared_similar = Enum.find(related.similar, &(&1.id == sim_two_a.id))
      assert Enum.map(shared_similar.labels, & &1.name) |> Enum.sort() == ["Notes", "Web"]
    end

    test "related_packages/1 handles empty labels and caps each section at four" do
      scope = user_scope_fixture()
      no_labels = package_fixture(scope, %{name: "rel-no-labels"})
      assert Packages.related_packages(no_labels) == %{ecosystem: [], similar: []}

      generic_current = package_fixture(scope, %{name: "rel-generic-current"})
      release_fixture(scope, generic_current, metadata: %{"labels" => ["Shared"]})

      for i <- 1..7 do
        package = package_fixture(scope, %{name: "rel-generic-#{i}"})
        release_fixture(scope, package, metadata: %{"labels" => ["Shared"]})
      end

      generic_related = Packages.related_packages(generic_current)
      assert generic_related.ecosystem == []

      assert Enum.map(generic_related.similar, & &1.name) ==
               Enum.map(1..4, &"rel-generic-#{&1}")

      ecosystem_current = package_fixture(scope, %{name: "rel-eco-current"})
      release_fixture(scope, ecosystem_current, metadata: %{"labels" => ["ecosystem:Group"]})

      for i <- 1..7 do
        package = package_fixture(scope, %{name: "rel-eco-#{i}"})
        release_fixture(scope, package, metadata: %{"labels" => ["ecosystem:Group"]})
      end

      ecosystem_related = Packages.related_packages(ecosystem_current)
      assert ecosystem_related.similar == []

      assert Enum.map(ecosystem_related.ecosystem, & &1.name) ==
               Enum.map(1..4, &"rel-eco-#{&1}")
    end
  end

  alias Luxpkgs.Repo

  defp set_status!(package, status) do
    package
    |> Ecto.Changeset.change(status: status)
    |> Repo.update!()
  end

  defp set_featured_at!(package, datetime) do
    package
    |> Ecto.Changeset.change(featured_at: datetime)
    |> Repo.update!()
  end

  defp label_names(package) do
    package
    |> Repo.preload(:labels)
    |> Map.fetch!(:labels)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  describe "visibility" do
    import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
    import Luxpkgs.PackagesFixtures

    test "get_package/1 hides non-active packages, get_package_any/1 does not" do
      scope = user_scope_fixture()
      package = package_fixture(scope) |> set_status!(:hidden)

      refute Packages.get_package(package.name)
      assert Packages.get_package_any(package.name).id == package.id
      assert Packages.get_package_any!(package.name).id == package.id
    end

    test "list_packages_paginated/1 excludes non-active packages" do
      scope = user_scope_fixture()
      package_fixture(scope)
      package_fixture(scope) |> set_status!(:hidden)
      package_fixture(scope) |> set_status!(:hidden)

      assert {:ok, {packages, meta}} = Packages.list_packages_paginated(%{})
      assert length(packages) == 1
      assert meta.total_count == 1
    end

    test "count_visible/0 counts only active packages" do
      scope = user_scope_fixture()
      package_fixture(scope)
      package_fixture(scope) |> set_status!(:hidden)
      package_fixture(scope) |> set_status!(:removed)

      assert Packages.count_visible() == 1
    end

    test "list_packages/3 excludes non-active packages" do
      scope = user_scope_fixture()
      package = package_fixture(scope) |> set_status!(:hidden)

      assert Packages.list_packages(:exact, package.name, []).packages == []
    end

    test "list_featured/1 returns curated active packages ordered by featured time" do
      scope = user_scope_fixture()

      package_fixture(scope, %{name: "featured_older"})
      |> set_featured_at!(~U[2026-11-01 10:00:00Z])

      package_fixture(scope, %{name: "featured_newer"})
      |> set_featured_at!(~U[2026-11-02 10:00:00Z])

      package_fixture(scope, %{name: "featured_hidden"})
      |> set_featured_at!(~U[2026-11-03 10:00:00Z])
      |> set_status!(:hidden)

      package_fixture(scope, %{name: "featured_removed"})
      |> set_featured_at!(~U[2026-11-04 10:00:00Z])
      |> set_status!(:removed)

      package_fixture(scope, %{name: "not_featured"})

      assert Enum.map(Packages.list_featured(4), & &1.name) == [
               "featured_newer",
               "featured_older"
             ]
    end

    test "list_popular/1 ranks active packages by downloads and excludes non-active packages" do
      scope = user_scope_fixture()
      popular = package_fixture(scope, %{name: "popular_first"})
      less_popular = package_fixture(scope, %{name: "popular_second"})
      hidden = package_fixture(scope, %{name: "popular_hidden"}) |> set_status!(:hidden)

      popular_release = release_fixture(scope, popular)
      less_release = release_fixture(scope, less_popular)
      hidden_release = release_fixture(scope, hidden)

      for _ <- 1..2, do: Packages.increment_release_download_count(popular_release)
      Packages.increment_release_download_count(less_release)
      for _ <- 1..5, do: Packages.increment_release_download_count(hidden_release)

      assert [%{id: first}, %{id: second}] = Packages.list_popular(4)
      assert first == popular.id
      assert second == less_popular.id
    end

    test "total_downloads_by_user/1 excludes non-active packages" do
      scope = user_scope_fixture()
      hidden = package_fixture(scope) |> set_status!(:hidden)
      release = release_fixture(scope, hidden)
      Packages.increment_release_download_count(release)

      assert Packages.total_downloads_by_user(scope.user) == 0
    end

    test "get_package_by_user_and_name/2 excludes non-active packages" do
      scope = user_scope_fixture()
      package = package_fixture(scope) |> set_status!(:hidden)

      refute Packages.get_package_by_user_and_name(scope.user, package.name)
    end

    test "get_public_release/1 only returns releases of active packages" do
      scope = user_scope_fixture()
      release = release_fixture(scope)
      assert Packages.get_public_release(release.id).id == release.id

      Luxpkgs.Packages.Package |> Repo.get!(release.package_id) |> set_status!(:hidden)
      refute Packages.get_public_release(release.id)
    end

    test "increment_release_download_count/1 increments atomically" do
      scope = user_scope_fixture()
      release = release_fixture(scope)

      Packages.increment_release_download_count(release)
      Packages.increment_release_download_count(release)

      assert Repo.get!(Luxpkgs.Packages.Release, release.id).download_count == 2
    end
  end

  describe "moderation" do
    import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
    import Luxpkgs.AdminFixtures
    import Luxpkgs.PackagesFixtures

    alias Luxpkgs.Packages.Package

    test "hide_package/2 hides the package and records an audit event" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      admin = admin_fixture(%{role: :moderator})

      assert {:ok, hidden} = Packages.hide_package(admin, package)
      assert hidden.status == :hidden

      assert [event] = Luxpkgs.Audit.list_events()
      assert event.action == "package.hidden"
      assert event.actor_admin_id == admin.id
      assert event.target_id == package.id
    end

    test "hide_package/2 clears the search cache" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      admin = admin_fixture(%{role: :moderator})

      assert Packages.list_packages(:exact, package.name, []).packages != []
      assert {:ok, _package} = Packages.hide_package(admin, package)
      assert Packages.list_packages(:exact, package.name, []).packages == []
    end

    test "flag_oversized_source/2 hides the package once" do
      scope = user_scope_fixture()
      package = package_fixture(scope)

      assert {:ok, hidden} = Packages.flag_oversized_source(package, "pkg-1.0.0.rockspec")
      assert hidden.status == :hidden

      assert [event] = Luxpkgs.Audit.list_events()
      assert event.action == "package.source_oversized"
      assert event.actor_label == "system"
      assert event.target_id == package.id

      assert event.metadata == %{
               "path" => "pkg-1.0.0.rockspec",
               "from" => "active",
               "to" => "hidden"
             }

      assert {:ok, _hidden} =
               Packages.flag_oversized_source(
                 Repo.get!(Package, package.id),
                 "pkg-1.0.0.rockspec"
               )

      assert [_event] = Luxpkgs.Audit.list_events()
    end

    test "unhide_package/2 makes a hidden package visible again" do
      scope = user_scope_fixture()
      package = package_fixture(scope) |> set_status!(:hidden)
      admin = admin_fixture(%{role: :moderator})

      assert {:ok, active} = Packages.unhide_package(admin, package)
      assert active.status == :active
    end

    test "remove_package/3 removes active and hidden packages" do
      scope = user_scope_fixture()
      active = package_fixture(scope)
      hidden = package_fixture(scope) |> set_status!(:hidden)
      admin = admin_fixture(%{role: :admin})

      assert {:ok, %{status: :removed}} = Packages.remove_package(admin, active)
      assert {:ok, %{status: :removed}} = Packages.remove_package(admin, hidden)

      actions = Enum.map(Luxpkgs.Audit.list_events(), & &1.action)
      assert Enum.count(actions, &(&1 == "package.removed")) == 2
    end

    test "remove_package/3 clears the search cache and restore makes the package visible again" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      admin = admin_fixture(%{role: :admin})

      assert Packages.list_packages(:exact, package.name, []).packages != []

      assert {:ok, removed} = Packages.remove_package(admin, package)
      assert Packages.list_packages(:exact, package.name, []).packages == []

      assert {:ok, restored} = Packages.restore_package(admin, removed)
      assert restored.status == :active
      assert Packages.list_packages(:exact, package.name, []).packages != []
    end

    test "a removed package can be hidden again" do
      scope = user_scope_fixture()
      package = package_fixture(scope) |> set_status!(:removed)
      admin = admin_fixture(%{role: :admin})

      assert {:ok, hidden} = Packages.hide_package(admin, package)
      assert hidden.status == :hidden
    end

    test "restore_package/2 rejects packages that are not removed" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      admin = admin_fixture(%{role: :admin})

      assert {:error, :invalid_transition} = Packages.restore_package(admin, package)
    end

    test "moderators cannot remove or restore packages" do
      scope = user_scope_fixture()
      active = package_fixture(scope)
      removed = package_fixture(scope) |> set_status!(:removed)
      moderator = admin_fixture(%{role: :moderator})

      assert {:error, :insufficient_permissions} = Packages.remove_package(moderator, active)
      assert {:error, :insufficient_permissions} = Packages.remove_package(moderator, removed)
      assert {:error, :insufficient_permissions} = Packages.restore_package(moderator, removed)
    end

    test "moderators cannot feature packages" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      moderator = admin_fixture(%{role: :moderator})

      assert {:error, :insufficient_permissions} = Packages.feature_package(moderator, package)
    end

    test "admins can feature and unfeature packages" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      admin = admin_fixture(%{role: :admin})

      assert {:ok, featured} = Packages.feature_package(admin, package)
      assert featured.featured_at

      assert {:ok, unfeatured} = Packages.unfeature_package(admin, featured)
      refute unfeatured.featured_at

      assert [unfeatured_event, featured_event] = Luxpkgs.Audit.list_events()
      assert unfeatured_event.action == "package.unfeatured"
      assert unfeatured_event.metadata == %{"featured" => false}
      assert featured_event.action == "package.featured"
      assert featured_event.metadata == %{"featured" => true}
    end

    test "list_packages_admin/1 filters by search, status and featured" do
      scope = user_scope_fixture()
      active = package_fixture(scope, %{name: "admin_active"})
      hidden = package_fixture(scope, %{name: "admin_hidden"}) |> set_status!(:hidden)
      removed = package_fixture(scope, %{name: "admin_removed"}) |> set_status!(:removed)
      admin = admin_fixture(%{role: :admin})
      {:ok, featured} = Packages.feature_package(admin, active)

      ids =
        Packages.list_packages_admin(search: scope.user.username).packages
        |> Enum.map(& &1.id)
        |> Enum.sort()

      assert ids == Enum.sort([active.id, hidden.id, removed.id])

      assert [%{id: id}] = Packages.list_packages_admin(status: "hidden").packages
      assert id == hidden.id

      assert [%{id: removed_id}] = Packages.list_packages_admin(status: "removed").packages
      assert removed_id == removed.id

      assert [%{id: id}] = Packages.list_packages_admin(featured: "true").packages
      assert id == featured.id

      assert Packages.list_packages_admin(search: "admin_active").total_count == 1
    end

    test "list_packages_admin/1 rejects unknown filter values" do
      assert_raise FunctionClauseError, fn ->
        Packages.list_packages_admin(status: "bogus")
      end

      assert_raise FunctionClauseError, fn ->
        Packages.list_packages_admin(featured: "bogus")
      end
    end
  end

  describe "transfer_package/3" do
    import Luxpkgs.AccountsFixtures
    import Luxpkgs.AdminFixtures
    import Luxpkgs.PackagesFixtures

    alias Luxpkgs.Packages.Package

    test "transfers a deleted owner's package and records an audit event" do
      admin_user = user_fixture()
      admin = admin_fixture(%{user: admin_user, role: :admin})
      package = deleted_owner_package_fixture(%{name: "orphan_transfer"})
      new_owner = user_fixture()

      assert {:ok, transferred} = Packages.transfer_package(admin, package, new_owner)
      assert transferred.user_id == new_owner.id
      assert Luxpkgs.Repo.get!(Package, package.id).user_id == new_owner.id

      assert [event] =
               Luxpkgs.Audit.list_events(target_type: "package", target_id: package.id)

      assert event.action == "package.transferred"
      assert event.actor_label == admin_user.username
      assert event.metadata["to_id"] == new_owner.id
      assert event.metadata["from_id"] == package.user_id
    end

    test "moderators cannot transfer packages" do
      package = deleted_owner_package_fixture()
      moderator = admin_fixture(%{role: :moderator})
      new_owner = user_fixture()

      assert {:error, :insufficient_permissions} =
               Packages.transfer_package(moderator, package, new_owner)
    end

    test "only packages owned by the deleted account can be transferred" do
      scope = user_scope_fixture()
      package = package_fixture(scope)
      admin = admin_fixture(%{role: :admin})
      new_owner = user_fixture()

      assert {:error, :owner_active} = Packages.transfer_package(admin, package, new_owner)
    end

    test "the deleted sentinel cannot be the new owner" do
      package = deleted_owner_package_fixture()
      admin = admin_fixture(%{role: :admin})
      sentinel = Luxpkgs.Accounts.deleted_user()

      assert {:error, :invalid_target} = Packages.transfer_package(admin, package, sentinel)
    end

    test "suspended users cannot receive packages" do
      package = deleted_owner_package_fixture()
      admin = admin_fixture(%{role: :admin})
      target = user_fixture()
      assert {:ok, suspended, _tokens} = Luxpkgs.Accounts.suspend_user(admin, target, "Spam")

      assert {:error, :suspended_target} = Packages.transfer_package(admin, package, suspended)
    end
  end
end
