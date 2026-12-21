defmodule Luxpkgs.Packages.DependencyGraphTest do
  use Luxpkgs.DataCase, async: false

  import Luxpkgs.AccountsFixtures, only: [user_scope_fixture: 0]
  import Luxpkgs.PackagesFixtures

  alias Luxpkgs.AdminFixtures
  alias Luxpkgs.Packages
  alias Luxpkgs.Packages.DependencyGraph
  alias Luxpkgs.Repo

  setup do
    Cachex.clear(:package_graph_cache)
    :ok
  end

  test "builds a dependencies graph with runtime and build edges" do
    scope = user_scope_fixture()
    root = create_package(scope, "root-pkg")
    lib_a = create_package(scope, "lib-a")
    lib_b = create_package(scope, "lib-b")
    builder = create_package(scope, "builder")

    create_release(scope, root, "1.0.0")
    create_release(scope, lib_a, "1.0.0")
    create_release(scope, lib_a, "1.5.0")
    create_release(scope, lib_a, "2.0.0")
    create_release(scope, lib_b, "1.2.0")
    create_release(scope, lib_b, "1.2.5")
    create_release(scope, lib_b, "1.3.0")
    create_release(scope, builder, "1.0.0")
    create_release(scope, builder, "1.2.0")

    create_release(scope, root, "2.0.0",
      runtime: ["lib-a >= 1.0", "lib-b ~> 1.2", "lua >= 5.1", "luajit >= 2.0"],
      build: ["builder >= 1.0"]
    )

    assert {:ok, payload} = DependencyGraph.fetch(:dependencies, "root-pkg")
    assert payload.schema_version == 2
    assert payload.kind == :dependencies
    assert payload.package == "root-pkg"
    assert payload.root_version == "2.0.0"
    assert payload.available_versions == ["2.0.0", "1.0.0"]
    assert payload.root_id == "root-pkg@2.0.0"
    assert payload.truncated == false
    assert {:ok, _json} = Jason.encode(payload)

    nodes = Map.new(payload.nodes, &{&1.id, &1})

    assert Map.keys(nodes) |> Enum.sort() == [
             "builder@1.2.0",
             "lib-a@2.0.0",
             "lib-b@1.2.5",
             "root-pkg@2.0.0"
           ]

    root_node = nodes["root-pkg@2.0.0"]
    assert root_node.kind == :root
    assert root_node.depth == 0
    assert root_node.radius == 12
    assert root_node.summary == "Summary for root-pkg"
    assert root_node.missing == false

    assert %{kind: :runtime, constraint: ">= 1.0", radius: 8, summary: "Summary for lib-a"} =
             nodes["lib-a@2.0.0"]

    assert %{kind: :runtime, constraint: "~> 1.2", radius: 8} = nodes["lib-b@1.2.5"]
    assert %{kind: :build, constraint: ">= 1.0", radius: 7} = nodes["builder@1.2.0"]

    edges = Map.new(payload.edges, fn edge -> {{edge.from, edge.to}, edge} end)

    assert Enum.all?(payload.edges, fn edge -> edge.from == payload.root_id end)

    assert %{kind: :runtime, constraint: ">= 1.0"} =
             edges[{"root-pkg@2.0.0", "lib-a@2.0.0"}]

    assert %{kind: :runtime, constraint: "~> 1.2"} =
             edges[{"root-pkg@2.0.0", "lib-b@1.2.5"}]

    assert %{kind: :build, constraint: ">= 1.0"} =
             edges[{"root-pkg@2.0.0", "builder@1.2.0"}]

    child_xs = Enum.map(["lib-a@2.0.0", "lib-b@1.2.5", "builder@1.2.0"], &nodes[&1].x)
    assert root_node.x == div(Enum.min(child_xs) + Enum.max(child_xs), 2)
    assert root_node.y < nodes["lib-a@2.0.0"].y

    assert {:ok, ^payload} = DependencyGraph.fetch(:dependencies, "root-pkg")
    DependencyGraph.invalidate()
    assert {:ok, ^payload} = DependencyGraph.fetch(:dependencies, "root-pkg")
  end

  test "uses missing nodes and collapses duplicate dependency edges" do
    scope = user_scope_fixture()
    root = create_package(scope, "missing-root")
    shared = create_package(scope, "shared")
    build_only = create_package(scope, "build-only")
    hidden = create_package(scope, "hidden-lib")

    create_release(scope, shared, "1.0.0")
    create_release(scope, build_only, "1.0.0")
    create_release(scope, hidden, "1.0.0")

    hidden
    |> Ecto.Changeset.change(status: :hidden)
    |> Repo.update!()

    create_release(scope, root, "1.0.0",
      runtime: ["ghost >= 2.0", "shared >= 1.0", "shared >= 1.0", "hidden-lib >= 1.0"],
      build: ["shared >= 1.0", "build-only >= 1.0", "shared >= 9.0"]
    )

    assert {:ok, payload} = DependencyGraph.fetch(:dependencies, "missing-root")
    nodes = Map.new(payload.nodes, &{&1.id, &1})

    assert nodes["shared@1.0.0"].kind == :runtime
    assert nodes["build-only@1.0.0"].kind == :build

    assert %{kind: :missing, missing: true, version: nil, summary: nil, radius: 7} =
             nodes["missing:ghost@>= 2.0"]

    assert nodes["missing:ghost@>= 2.0"].meta.reason == :package_not_found
    assert nodes["missing:hidden-lib@>= 1.0"].meta.reason == :package_not_found
    assert nodes["missing:shared@>= 9.0"].meta.reason == :no_matching_release
    assert nodes["missing:ghost@>= 2.0"].constraint == ">= 2.0"

    edges = Map.new(payload.edges, fn edge -> {{edge.from, edge.to}, edge} end)
    assert map_size(edges) == 5

    assert edges[{"missing-root@1.0.0", "shared@1.0.0"}].kind == :runtime
    assert edges[{"missing-root@1.0.0", "shared@1.0.0"}].constraint == ">= 1.0"
    assert edges[{"missing-root@1.0.0", "build-only@1.0.0"}].kind == :build
    assert edges[{"missing-root@1.0.0", "missing:ghost@>= 2.0"}].kind == :runtime
  end

  test "handles cycles, diamonds, and self dependencies" do
    scope = user_scope_fixture()
    cycle_a = create_package(scope, "cycle-a")
    cycle_b = create_package(scope, "cycle-b")
    branch_x = create_package(scope, "branch-x")
    branch_y = create_package(scope, "branch-y")
    shared = create_package(scope, "shared-z")

    create_release(scope, shared, "1.0.0")
    create_release(scope, branch_x, "1.0.0", runtime: ["shared-z >= 1.0"])

    create_release(scope, branch_y, "1.0.0", runtime: ["shared-z >= 1.0"])

    create_release(scope, cycle_b, "1.0.0", runtime: ["cycle-a >= 1.0", "shared-z >= 1.0"])

    create_release(scope, cycle_a, "1.0.0",
      runtime: [
        "cycle-b >= 1.0",
        "branch-x >= 1.0",
        "branch-y >= 1.0",
        "cycle-a >= 1.0"
      ]
    )

    assert {:ok, payload} = DependencyGraph.fetch(:dependencies, "cycle-a")
    assert length(payload.nodes) == 5
    assert length(payload.edges) == 7

    shared_nodes = Enum.filter(payload.nodes, &(&1.package == "shared-z"))
    assert [%{id: "shared-z@1.0.0", depth: 2}] = shared_nodes
    refute Enum.any?(payload.edges, fn edge -> edge.from == edge.to end)

    edge_pairs =
      MapSet.new(payload.edges, fn edge -> {edge.from, edge.to} end)

    assert MapSet.member?(edge_pairs, {"cycle-b@1.0.0", "cycle-a@1.0.0"})
    assert MapSet.member?(edge_pairs, {"branch-x@1.0.0", "shared-z@1.0.0"})
    assert MapSet.member?(edge_pairs, {"branch-y@1.0.0", "shared-z@1.0.0"})
  end

  test "truncates at the depth limit and reports omitted counts" do
    scope = user_scope_fixture()

    packages =
      for index <- 0..7 do
        create_package(scope, "chain-#{index}")
      end

    packages
    |> Enum.with_index()
    |> Enum.each(fn {package, index} ->
      runtime = if index < 7, do: ["chain-#{index + 1} >= 1.0"], else: []
      create_release(scope, package, "1.0.0", runtime: runtime)
    end)

    assert {:ok, payload} = DependencyGraph.fetch(:dependencies, "chain-0")
    assert length(payload.nodes) == 7
    assert payload.truncated == true

    assert payload.truncation == %{
             max_nodes: 250,
             max_depth: 6,
             omitted_nodes: 1,
             omitted_edges: 1
           }

    assert Enum.any?(payload.nodes, &(&1.id == "chain-6@1.0.0"))
    refute Enum.any?(payload.nodes, &(&1.id == "chain-7@1.0.0"))
  end

  test "truncates at the node limit and reports omitted counts" do
    scope = user_scope_fixture()
    root = create_package(scope, "node-cap-root")
    dependency_names = for index <- 1..252, do: "cap-#{index}"

    Enum.each(dependency_names, fn name ->
      package = create_package(scope, name)
      create_release(scope, package, "1.0.0")
    end)

    create_release(scope, root, "1.0.0", runtime: Enum.map(dependency_names, &"#{&1} >= 1.0"))

    assert {:ok, payload} = DependencyGraph.fetch(:dependencies, "node-cap-root")
    assert length(payload.nodes) == 250
    assert payload.truncated == true
    assert payload.truncation.max_nodes == 250
    assert payload.truncation.omitted_nodes == 3
    assert payload.truncation.omitted_edges == 3
  end

  test "builds a reverse dependents graph from latest active releases" do
    scope = user_scope_fixture()
    base = create_package(scope, "base")
    app = create_package(scope, "app")
    frontend = create_package(scope, "frontend")
    tool = create_package(scope, "tool")
    retired = create_package(scope, "retired-app")

    create_release(scope, base, "1.0.0")
    create_release(scope, base, "2.0.0")
    create_release(scope, app, "1.0.0", runtime: ["base >= 1.0, < 2.0"])
    create_release(scope, frontend, "1.0.0", runtime: ["app >= 1.0"])
    create_release(scope, tool, "1.0.0", build: ["base == 2.0.0"])
    create_release(scope, retired, "1.0.0", runtime: ["base >= 1.0"])
    create_release(scope, retired, "2.0.0")

    assert {:ok, payload} = DependencyGraph.fetch(:dependents, "base", "1.0.0")
    assert payload.available_versions == ["2.0.0", "1.0.0"]
    assert payload.root_id == "base@1.0.0"

    nodes = Map.new(payload.nodes, &{&1.id, &1})

    assert Map.keys(nodes) |> Enum.sort() == [
             "app@1.0.0",
             "base@1.0.0",
             "frontend@1.0.0"
           ]

    assert nodes["base@1.0.0"].depth == 0
    assert nodes["app@1.0.0"].kind == :runtime
    assert nodes["app@1.0.0"].depth == 1
    assert nodes["frontend@1.0.0"].depth == 2
    assert nodes["base@1.0.0"].x == nodes["app@1.0.0"].x
    assert nodes["app@1.0.0"].x == nodes["frontend@1.0.0"].x
    assert nodes["base@1.0.0"].y < nodes["app@1.0.0"].y

    edges = Map.new(payload.edges, fn edge -> {{edge.from, edge.to}, edge} end)

    assert %{kind: :runtime, constraint: ">= 1.0, < 2.0"} =
             edges[{"app@1.0.0", "base@1.0.0"}]

    assert %{kind: :runtime, constraint: ">= 1.0"} =
             edges[{"frontend@1.0.0", "app@1.0.0"}]

    assert {:ok, payload_two} = DependencyGraph.fetch(:dependents, "base", "2.0.0")
    nodes_two = Map.new(payload_two.nodes, &{&1.id, &1})
    assert Map.keys(nodes_two) |> Enum.sort() == ["base@2.0.0", "tool@1.0.0"]
    assert nodes_two["tool@1.0.0"].kind == :build

    assert [%{from: "tool@1.0.0", to: "base@2.0.0", kind: :build, constraint: "== 2.0.0"}] =
             payload_two.edges
  end

  test "invalidates cached graphs after package and release changes" do
    scope = user_scope_fixture()
    base = create_package(scope, "cache-base")
    dependent = create_package(scope, "cache-dependent")
    create_release(scope, base, "1.0.0")
    dependent_release = create_release(scope, dependent, "1.0.0", runtime: ["cache-base >= 1.0"])

    assert {:ok, payload} = DependencyGraph.fetch(:dependents, "cache-base")
    assert Enum.any?(payload.nodes, &(&1.package == "cache-dependent"))
    assert {:ok, 1} = Cachex.size(:package_graph_cache)

    assert {:ok, _yanked} = Packages.yank_release(scope, dependent_release)
    assert {:ok, 0} = Cachex.size(:package_graph_cache)

    assert {:ok, payload_after_yank} = DependencyGraph.fetch(:dependents, "cache-base")
    refute Enum.any?(payload_after_yank.nodes, &(&1.package == "cache-dependent"))

    admin = AdminFixtures.admin_fixture(%{role: :moderator})
    assert {:ok, _hidden} = Packages.hide_package(admin, base)
    assert {:ok, 0} = Cachex.size(:package_graph_cache)
  end

  test "returns direct dependency counts including missing and duplicate declarations" do
    scope = user_scope_fixture()
    source = create_package(scope, "source")
    dependency = create_package(scope, "dependency")
    create_release(scope, dependency, "1.0.0")

    create_release(scope, source, "1.0.0",
      runtime: [
        "dependency >= 1.0.0",
        "dependency >= 1.0.0",
        "missing-package >= 2.0.0",
        "lua >= 5.1",
        "source >= 1.0.0"
      ],
      build: ["dependency >= 1.0.0", "other-missing ~> 1.2"]
    )

    assert {:ok, %{dependencies: 3, dependents: 0}} =
             DependencyGraph.direct_counts(source)
  end

  test "returns direct dependent counts using latest active releases and constraints" do
    scope = user_scope_fixture()
    base = create_package(scope, "base")
    create_release(scope, base, "1.0.0")
    create_release(scope, base, "2.0.0")

    runtime_dependent = create_package(scope, "runtime-dependent")
    create_release(scope, runtime_dependent, "0.9.0", runtime: ["base >= 9.0.0"])

    create_release(scope, runtime_dependent, "1.0.0",
      runtime: ["base >= 1.0.0"],
      build: ["base >= 1.0.0"]
    )

    build_dependent = create_package(scope, "build-dependent")
    create_release(scope, build_dependent, "1.0.0", build: ["BASE == 1.0.0"])

    yanked_dependent = create_package(scope, "yanked-dependent")

    create_release(scope, yanked_dependent, "1.0.0",
      runtime: ["base >= 1.0.0"],
      yanked_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )

    incompatible_dependent = create_package(scope, "incompatible-dep")
    create_release(scope, incompatible_dependent, "1.0.0", runtime: ["base >= 2.0.0"])

    create_release(scope, base, "1.0.1", runtime: ["base >= 1.0.0"])

    assert {:ok, %{dependencies: 0, dependents: 2}} =
             DependencyGraph.direct_counts(base, "1.0.0")

    assert {:ok, %{dependencies: 0, dependents: 2}} =
             DependencyGraph.direct_counts("base", "2.0.0")
  end

  test "returns direct count errors for unavailable packages and versions" do
    scope = user_scope_fixture()
    hidden = create_package(scope, "count-yanked")
    root = create_package(scope, "count-root")

    create_release(scope, hidden, "1.0.0",
      yanked_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )

    create_release(scope, root, "1.0.0")

    assert {:error, :not_found} = DependencyGraph.direct_counts("missing")
    assert {:error, :no_releases} = DependencyGraph.direct_counts(hidden)
    assert {:error, :no_releases} = DependencyGraph.direct_counts(hidden, "9.9.9")
    assert {:error, :version_not_found} = DependencyGraph.direct_counts(root, "9.9.9")
    assert {:error, :invalid_package} = DependencyGraph.direct_counts(123)
  end

  test "returns errors for unavailable root packages and versions" do
    scope = user_scope_fixture()
    yanked_only = create_package(scope, "yanked-only")
    yanked_at = DateTime.utc_now() |> DateTime.truncate(:second)

    create_release(scope, yanked_only, "1.0.0", yanked_at: yanked_at)

    assert {:error, :not_found} = DependencyGraph.fetch(:dependencies, "unknown")
    assert {:error, :no_releases} = DependencyGraph.fetch(:dependencies, "yanked-only")

    root = create_package(scope, "version-root")
    create_release(scope, root, "1.0.0")
    create_release(scope, root, "2.0.0", yanked_at: yanked_at)

    assert {:error, :version_not_found} =
             DependencyGraph.fetch(:dependencies, "version-root", "2.0.0")

    assert {:error, :version_not_found} =
             DependencyGraph.fetch(:dependencies, "version-root", "9.9.9")

    assert {:error, :invalid_kind} =
             DependencyGraph.fetch(:other, "version-root")

    assert {:error, :invalid_package} = DependencyGraph.fetch(:dependencies, 123)
  end

  defp create_package(scope, name) do
    package_fixture(scope, %{name: name, summary: "Summary for #{name}"})
  end

  defp create_release(scope, package, version, opts \\ []) do
    metadata = %{
      "dependencies" => Keyword.get(opts, :runtime, []),
      "build_dependencies" => Keyword.get(opts, :build, [])
    }

    release_fixture(scope, package,
      version: version,
      metadata: metadata,
      yanked_at: Keyword.get(opts, :yanked_at)
    )
  end
end
