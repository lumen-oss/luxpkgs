defmodule Luxpkgs.Packages.DependencyGraph do
  import Ecto.Query

  alias Luxpkgs.Packages.DependencyConstraint
  alias Luxpkgs.Packages.Package
  alias Luxpkgs.Packages.Release
  alias Luxpkgs.Repo

  @schema_version 2
  @max_nodes 250
  @max_depth 6
  @horizontal_spacing 96
  @vertical_spacing 84
  @layout_padding 40
  @root_radius 12
  @runtime_radius 8
  @build_radius 7
  @missing_radius 7
  @dependency_pattern ~r/^(?<package>[A-Za-z0-9._-]+)s*(?<constraint>.*)$/
  @ignored_packages MapSet.new(["lua", "luajit"])

  def invalidate do
    Cachex.clear(:package_graph_cache)
    :ok
  end

  def fetch(kind, package, version \\ nil)

  def fetch(kind, _package, _version) when kind not in [:dependencies, :dependents],
    do: {:error, :invalid_kind}

  def fetch(kind, %Package{name: name}, version), do: fetch(kind, name, version)

  def fetch(kind, name, version) when is_binary(name) do
    with {:ok, root_package} <- get_active_package(name),
         {:ok, root_release, available_versions} <- select_root_release(root_package, version) do
      root_version = to_string(root_release.version)
      cache_key = {:package_graph, @schema_version, kind, root_package.name, root_version}

      case Cachex.get(:package_graph_cache, cache_key) do
        {:ok, nil} ->
          payload = compute_payload(kind, root_package, root_release, available_versions)
          Cachex.put(:package_graph_cache, cache_key, payload)
          {:ok, payload}

        {:ok, payload} ->
          {:ok, payload}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def fetch(_kind, _name, _version), do: {:error, :invalid_package}

  def direct_counts(package, version \\ nil)

  def direct_counts(%Package{name: name}, version) do
    direct_counts(name, version)
  end

  def direct_counts(name, version) when is_binary(name) do
    with {:ok, root_package} <- get_active_package(name),
         {:ok, root_release, _available_versions} <- select_root_release(root_package, version) do
      root_id = node_id(root_package.name, to_string(root_release.version))

      {:ok,
       %{
         dependencies: direct_dependency_count(root_release, root_id),
         dependents: direct_dependent_count(root_package, root_release, root_id)
       }}
    end
  end

  def direct_counts(_package, _version), do: {:error, :invalid_package}

  defp direct_dependency_count(root_release, root_id) do
    dependencies = release_dependencies(root_release)

    names =
      dependencies
      |> Enum.map(fn {package_name, _constraint, _kind} -> String.downcase(package_name) end)
      |> Enum.uniq()

    index =
      if names == [] do
        %{}
      else
        from(p in Package,
          where: p.status == :active and fragment("lower(?)", p.name) in ^names,
          order_by: [asc: p.name, asc: p.id],
          preload: [:releases]
        )
        |> Repo.all()
        |> package_index()
      end

    dependencies
    |> Enum.map(fn {package_name, constraint, _kind} ->
      case resolve_dependency(package_name, constraint, index) do
        {:ok, package, release} -> node_id(package.name, to_string(release.version))
        {:missing, _reason} -> missing_node_id(package_name, constraint)
      end
    end)
    |> Enum.reject(&(&1 == root_id))
    |> MapSet.new()
    |> MapSet.size()
  end

  defp direct_dependent_count(root_package, root_release, root_id) do
    root_name = String.downcase(root_package.name)
    root_version = to_string(root_release.version)

    candidate_ids =
      from(p in Package,
        join: r in Release,
        on: r.package_id == p.id,
        where:
          p.status == :active and is_nil(r.yanked_at) and
            fragment(
              "luxpkgs_dependency_names(?) @> ARRAY[?]::text[]",
              r.metadata,
              ^root_name
            ),
        distinct: true,
        select: p.id
      )
      |> Repo.all()

    if candidate_ids == [] do
      0
    else
      from(p in Package,
        where: p.status == :active and p.id in ^candidate_ids,
        order_by: [asc: p.name, asc: p.id],
        preload: [:releases]
      )
      |> Repo.all()
      |> Enum.count(fn package ->
        package.id != root_package.id and
          depends_on_root?(package, root_id, root_name, root_version)
      end)
    end
  end

  defp depends_on_root?(package, root_id, root_name, root_version) do
    case active_releases(package) do
      [release | _] ->
        node_id(package.name, to_string(release.version)) != root_id and
          Enum.any?(release_dependencies(release), fn {package_name, constraint, _kind} ->
            String.downcase(package_name) == root_name and
              constraint_matches?(root_version, constraint)
          end)

      [] ->
        false
    end
  end

  defp get_active_package(name) do
    case Package
         |> where([p], p.status == :active and p.name == ^name)
         |> preload(:releases)
         |> Repo.one() do
      nil -> {:error, :not_found}
      package -> {:ok, package}
    end
  end

  defp select_root_release(package, version) do
    releases = active_releases(package)

    if releases == [] do
      {:error, :no_releases}
    else
      available_versions = Enum.map(releases, &to_string(&1.version))

      with {:ok, requested} <- normalize_version(version) do
        case requested do
          nil ->
            {:ok, hd(releases), available_versions}

          requested ->
            case Enum.find(releases, &(to_string(&1.version) == requested)) do
              nil -> {:error, :version_not_found}
              release -> {:ok, release, available_versions}
            end
        end
      end
    end
  end

  defp normalize_version(nil), do: {:ok, nil}
  defp normalize_version(""), do: {:ok, nil}
  defp normalize_version(%Version{} = version), do: {:ok, to_string(version)}

  defp normalize_version(version) when is_binary(version) do
    trimmed = String.trim(version)
    if trimmed == "", do: {:ok, nil}, else: {:ok, trimmed}
  end

  defp normalize_version(_version), do: {:error, :invalid_version}

  defp active_releases(package) do
    package.releases
    |> Enum.reject(& &1.yanked_at)
    |> sort_releases_desc()
  end

  defp sort_releases_desc(releases), do: Enum.sort(releases, &release_before?/2)

  defp release_before?(left, right) do
    left_version = to_string(left.version)
    right_version = to_string(right.version)

    case DependencyConstraint.compare_versions(left_version, right_version) do
      :gt -> true
      :lt -> false
      :eq -> {left_version, left.id} > {right_version, right.id}
      :error -> left_version > right_version
    end
  end

  defp compute_payload(kind, root_package, root_release, available_versions) do
    active_packages = load_active_packages()
    root_node = root_node(root_package, root_release)
    state = init_state(root_node)

    state =
      case kind do
        :dependencies -> traverse_dependencies(state, root_release, active_packages)
        :dependents -> traverse_dependents(state, root_release, active_packages)
      end

    {nodes, view_box} = layout_nodes(state)
    edges = Enum.map(state.edge_order, &Map.fetch!(state.edges, &1))
    truncated = state.omitted_nodes > 0 or state.omitted_edges > 0

    %{
      schema_version: @schema_version,
      kind: kind,
      package: root_package.name,
      root_version: to_string(root_release.version),
      root_id: root_node.id,
      available_versions: available_versions,
      nodes: nodes,
      edges: edges,
      view_box: view_box,
      truncated: truncated,
      truncation: %{
        max_nodes: @max_nodes,
        max_depth: @max_depth,
        omitted_nodes: state.omitted_nodes,
        omitted_edges: state.omitted_edges
      }
    }
  end

  defp load_active_packages do
    Package
    |> where([p], p.status == :active)
    |> order_by([p], asc: p.name, asc: p.id)
    |> preload(:releases)
    |> Repo.all()
  end

  defp root_node(package, release) do
    version = to_string(release.version)

    %{
      id: node_id(package.name, version),
      package: package.name,
      label: package.name,
      version: version,
      kind: :root,
      summary: package.summary,
      constraint: nil,
      parent_id: nil,
      meta: %{},
      missing: false,
      depth: 0
    }
  end

  defp init_state(root_node) do
    %{
      nodes: %{root_node.id => root_node},
      node_order: [root_node.id],
      edges: %{},
      edge_order: [],
      children: %{},
      omitted_nodes: 0,
      omitted_edges: 0
    }
  end

  defp node_id(package_name, version), do: "#{package_name}@#{version}"

  defp missing_node_id(package_name, constraint) do
    if is_binary(constraint) and constraint != "" do
      "missing:#{package_name}@#{constraint}"
    else
      "missing:#{package_name}"
    end
  end

  defp package_index(active_packages) do
    Enum.reduce(active_packages, %{}, fn package, index ->
      entry = %{package: package, releases: active_releases(package)}
      index = Map.put(index, package.name, entry)
      Map.put(index, String.downcase(package.name), entry)
    end)
  end

  defp traverse_dependencies(state, root_release, active_packages) do
    index = package_index(active_packages)
    queue = :queue.in({hd(state.node_order), root_release}, :queue.new())
    dependency_loop(state, queue, index)
  end

  defp dependency_loop(state, queue, index) do
    case :queue.out(queue) do
      {:empty, _queue} ->
        state

      {{:value, {node_id, release}}, queue} ->
        current = Map.fetch!(state.nodes, node_id)

        {state, queue} =
          Enum.reduce(release_dependencies(release), {state, queue}, fn {package_name, constraint,
                                                                         kind},
                                                                        {state, queue} ->
            case resolve_dependency(package_name, constraint, index) do
              {:ok, package, dependency_release} ->
                dependency_version = to_string(dependency_release.version)
                target_id = node_id(package.name, dependency_version)

                if target_id == current.id do
                  {state, queue}
                else
                  case ensure_node(
                         state,
                         queue,
                         target_id,
                         package,
                         dependency_release,
                         kind,
                         constraint,
                         current
                       ) do
                    {:ok, state, queue} ->
                      {add_edge(state, current.id, target_id, kind, constraint), queue}

                    {:omit, state} ->
                      {state, queue}
                  end
                end

              {:missing, reason} ->
                target_id = missing_node_id(package_name, constraint)

                case ensure_missing_node(
                       state,
                       target_id,
                       package_name,
                       constraint,
                       reason,
                       current
                     ) do
                  {:ok, state} ->
                    {add_edge(state, current.id, target_id, kind, constraint), queue}

                  {:omit, state} ->
                    {state, queue}
                end
            end
          end)

        dependency_loop(state, queue, index)
    end
  end

  defp resolve_dependency(package_name, constraint, index) do
    entry = Map.get(index, package_name) || Map.get(index, String.downcase(package_name))

    case entry do
      nil ->
        {:missing, :package_not_found}

      %{package: package, releases: releases} ->
        case find_matching_release(releases, constraint) do
          nil -> {:missing, :no_matching_release}
          release -> {:ok, package, release}
        end
    end
  end

  defp find_matching_release(releases, constraint) do
    Enum.find(releases, fn release ->
      constraint_matches?(to_string(release.version), constraint)
    end)
  end

  defp constraint_matches?(version, constraint) do
    constraint_text = if is_binary(constraint) and constraint != "", do: constraint, else: "*"
    DependencyConstraint.satisfies?(version, constraint_text)
  end

  defp traverse_dependents(state, root_release, active_packages) do
    index = build_reverse_index(active_packages)
    queue = :queue.in({hd(state.node_order), root_release}, :queue.new())
    dependents_loop(state, queue, index)
  end

  defp build_reverse_index(active_packages) do
    active_packages
    |> Enum.flat_map(fn package ->
      case List.first(active_releases(package)) do
        nil ->
          []

        release ->
          Enum.map(release_dependencies(release), fn {dependency_name, constraint, kind} ->
            %{
              dependent_package: package,
              release: release,
              dependency_name: String.downcase(dependency_name),
              constraint: constraint,
              kind: kind
            }
          end)
      end
    end)
    |> Enum.group_by(& &1.dependency_name)
  end

  defp dependents_loop(state, queue, index) do
    case :queue.out(queue) do
      {:empty, _queue} ->
        state

      {{:value, {node_id, release}}, queue} ->
        current = Map.fetch!(state.nodes, node_id)
        current_version = to_string(release.version)

        matching_dependents =
          index
          |> Map.get(String.downcase(current.package), [])
          |> Enum.filter(&constraint_matches?(current_version, &1.constraint))
          |> choose_dependent_relations()

        {state, queue} =
          Enum.reduce(matching_dependents, {state, queue}, fn entry, {state, queue} ->
            dependent_package = entry.dependent_package
            dependent_release = entry.release
            dependent_version = to_string(dependent_release.version)
            dependent_id = node_id(dependent_package.name, dependent_version)

            if dependent_id == current.id do
              {state, queue}
            else
              case ensure_node(
                     state,
                     queue,
                     dependent_id,
                     dependent_package,
                     dependent_release,
                     entry.kind,
                     entry.constraint,
                     current
                   ) do
                {:ok, state, queue} ->
                  state =
                    add_edge(
                      state,
                      dependent_id,
                      current.id,
                      entry.kind,
                      entry.constraint
                    )

                  {state, queue}

                {:omit, state} ->
                  {state, queue}
              end
            end
          end)

        dependents_loop(state, queue, index)
    end
  end

  defp choose_dependent_relations(entries) do
    entries
    |> Enum.group_by(& &1.dependent_package.id)
    |> Enum.map(fn {_package_id, matches} ->
      sorted =
        Enum.sort_by(matches, fn entry ->
          {kind_rank(entry.kind), entry.constraint || "", entry.release.id}
        end)

      Enum.find(sorted, &(&1.kind == :runtime)) || hd(sorted)
    end)
    |> Enum.sort_by(fn entry ->
      {String.downcase(entry.dependent_package.name), entry.dependent_package.id,
       entry.release.id}
    end)
  end

  defp kind_rank(:runtime), do: 0
  defp kind_rank(:build), do: 1
  defp kind_rank(_kind), do: 2

  defp ensure_node(state, queue, node_id, package, release, kind, constraint, parent) do
    case Map.get(state.nodes, node_id) do
      nil ->
        depth = parent.depth + 1

        if depth > @max_depth or map_size(state.nodes) >= @max_nodes do
          {:omit,
           %{
             state
             | omitted_nodes: state.omitted_nodes + 1,
               omitted_edges: state.omitted_edges + 1
           }}
        else
          node = dependency_node(package, release, kind, constraint, depth, parent.id)

          state = %{
            state
            | nodes: Map.put(state.nodes, node_id, node),
              node_order: state.node_order ++ [node_id],
              children: Map.update(state.children, parent.id, [node_id], &(&1 ++ [node_id]))
          }

          {:ok, state, :queue.in({node_id, release}, queue)}
        end

      existing ->
        merged_kind = merge_node_kind(existing.kind, kind)

        existing =
          if merged_kind == existing.kind, do: existing, else: %{existing | kind: merged_kind}

        {:ok, %{state | nodes: Map.put(state.nodes, node_id, existing)}, queue}
    end
  end

  defp ensure_missing_node(state, node_id, package_name, constraint, reason, parent) do
    case Map.get(state.nodes, node_id) do
      nil ->
        depth = parent.depth + 1

        if depth > @max_depth or map_size(state.nodes) >= @max_nodes do
          {:omit,
           %{
             state
             | omitted_nodes: state.omitted_nodes + 1,
               omitted_edges: state.omitted_edges + 1
           }}
        else
          node = missing_node(package_name, constraint, reason, depth, parent.id)

          {:ok,
           %{
             state
             | nodes: Map.put(state.nodes, node_id, node),
               node_order: state.node_order ++ [node_id],
               children: Map.update(state.children, parent.id, [node_id], &(&1 ++ [node_id]))
           }}
        end

      _existing ->
        {:ok, state}
    end
  end

  defp dependency_node(package, release, kind, constraint, depth, parent_id) do
    version = to_string(release.version)

    %{
      id: node_id(package.name, version),
      package: package.name,
      label: package.name,
      version: version,
      kind: kind,
      summary: package.summary,
      constraint: constraint,
      parent_id: parent_id,
      meta: %{},
      missing: false,
      depth: depth
    }
  end

  defp missing_node(package_name, constraint, reason, depth, parent_id) do
    %{
      id: missing_node_id(package_name, constraint),
      package: package_name,
      label: package_name,
      version: nil,
      kind: :missing,
      summary: nil,
      constraint: constraint,
      parent_id: parent_id,
      meta: %{reason: reason},
      missing: true,
      depth: depth
    }
  end

  defp merge_node_kind(existing, incoming) do
    cond do
      existing == :root or incoming == :root -> :root
      existing == :runtime or incoming == :runtime -> :runtime
      existing == :build or incoming == :build -> :build
      existing == :missing or incoming == :missing -> :missing
      true -> existing
    end
  end

  defp add_edge(state, from, to, kind, constraint) do
    if from == to do
      state
    else
      key = {from, to}

      case Map.get(state.edges, key) do
        nil ->
          edge = %{from: from, to: to, kind: kind, constraint: constraint}

          %{
            state
            | edges: Map.put(state.edges, key, edge),
              edge_order: state.edge_order ++ [key]
          }

        %{kind: :runtime} ->
          state

        %{kind: :build} = edge ->
          if kind == :runtime do
            %{
              state
              | edges: Map.put(state.edges, key, %{edge | kind: :runtime, constraint: constraint})
            }
          else
            state
          end
      end
    end
  end

  defp release_dependencies(%Release{metadata: metadata}) when is_map(metadata) do
    runtime = metadata_list(metadata, "dependencies", :dependencies)
    build = metadata_list(metadata, "build_dependencies", :build_dependencies)

    (Enum.map(runtime, &{&1, :runtime}) ++ Enum.map(build, &{&1, :build}))
    |> Enum.flat_map(fn {declaration, kind} ->
      case parse_dependency(declaration) do
        nil ->
          []

        {package_name, constraint} ->
          if MapSet.member?(@ignored_packages, String.downcase(package_name)) do
            []
          else
            [{package_name, constraint, kind}]
          end
      end
    end)
  end

  defp release_dependencies(_release), do: []

  defp metadata_list(metadata, string_key, atom_key) do
    value =
      case Map.get(metadata, string_key) do
        list when is_list(list) -> list
        _ -> Map.get(metadata, atom_key)
      end

    case value do
      list when is_list(list) -> Enum.filter(list, &is_binary/1)
      _ -> []
    end
  end

  defp parse_dependency(declaration) when is_binary(declaration) do
    case Regex.named_captures(@dependency_pattern, String.trim(declaration)) do
      nil ->
        nil

      %{"package" => package_name, "constraint" => constraint_text} ->
        constraint = String.trim(constraint_text)
        constraint = if constraint == "", do: nil, else: constraint
        {package_name, constraint}
    end
  end

  defp parse_dependency(_declaration), do: nil

  defp layout_nodes(state) do
    root_id = hd(state.node_order)
    {positions, _next_x} = layout_subtree(root_id, 0, state.children, 0)
    xs = positions |> Map.values() |> Enum.map(& &1.x)
    ys = positions |> Map.values() |> Enum.map(& &1.y)
    raw_min_x = Enum.min(xs)
    raw_max_x = Enum.max(xs)
    raw_max_y = Enum.max(ys)
    shift_x = @layout_padding - raw_min_x
    shift_y = @layout_padding
    width = raw_max_x - raw_min_x + 2 * @layout_padding
    height = raw_max_y + 2 * @layout_padding

    nodes =
      Enum.map(state.node_order, fn id ->
        node = Map.fetch!(state.nodes, id)
        position = Map.fetch!(positions, id)

        Map.merge(node, %{
          x: position.x + shift_x,
          y: position.y + shift_y,
          radius: radius_for(node.kind)
        })
      end)

    {nodes, %{min_x: 0, min_y: 0, width: width, height: height}}
  end

  defp layout_subtree(node_id, depth, children, next_x) do
    case Map.get(children, node_id, []) do
      [] ->
        position = %{x: next_x * @horizontal_spacing, y: depth * @vertical_spacing}
        {%{node_id => position}, next_x + 1}

      child_ids ->
        {child_positions, next_x} =
          Enum.reduce(child_ids, {%{}, next_x}, fn child_id, {positions, next_leaf} ->
            {child_positions, next_leaf_after} =
              layout_subtree(child_id, depth + 1, children, next_leaf)

            {Map.merge(positions, child_positions), next_leaf_after}
          end)

        first_x = Map.fetch!(child_positions, hd(child_ids)).x
        last_x = Map.fetch!(child_positions, List.last(child_ids)).x
        x = div(first_x + last_x, 2)

        {Map.put(child_positions, node_id, %{x: x, y: depth * @vertical_spacing}), next_x}
    end
  end

  defp radius_for(:root), do: @root_radius
  defp radius_for(:runtime), do: @runtime_radius
  defp radius_for(:build), do: @build_radius
  defp radius_for(:missing), do: @missing_radius
end
