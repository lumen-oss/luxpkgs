defmodule Luxpkgs.Manifests do
  import Ecto.Query

  alias Luxpkgs.Packages.DependencyConstraint
  alias Luxpkgs.Packages.Release
  alias Luxpkgs.Repo

  @key {__MODULE__, :snapshot}
  @lua_versions ~w(5.1 5.2 5.3 5.4 5.5)
  @dev_version ~r/^(?:scm|cvs|svn|git|dev)-/i
  @dependency_pattern ~r/^([A-Za-z0-9_.-]+)\s*(.*)$/s

  def get(filename) when is_binary(filename), do: get(:stable, filename)

  def get(channel, filename) when channel in [:stable, :dev] and is_binary(filename) do
    snapshot =
      case :persistent_term.get(@key, nil) do
        %{stable: _, dev: _} = snapshot -> snapshot
        _ -> rebuild()
      end

    snapshot |> Map.fetch!(channel) |> Map.fetch!(:entries) |> Map.fetch(filename)
  end

  def rebuild do
    previous = :persistent_term.get(@key, %{})
    releases = load_releases()
    latest_updates = latest_updates()

    {stable_releases, dev_releases} =
      Enum.split_with(releases, fn {_package, version, _metadata} ->
        stable_version?(version)
      end)

    snapshot = %{
      stable:
        build_channel(
          stable_releases,
          Map.get(latest_updates, :stable),
          Map.get(previous, :stable)
        ),
      dev:
        build_channel(
          dev_releases,
          Map.get(latest_updates, :dev),
          Map.get(previous, :dev)
        )
    }

    :persistent_term.put(@key, snapshot)
    snapshot
  end

  def reset do
    :persistent_term.erase(@key)
  end

  defp build_channel(releases, edited_at, previous) do
    raw_entries = build_raw_entries(releases)
    last_modified = next_last_modified(edited_at, raw_entries, previous)

    entries =
      Map.new(raw_entries, fn {filename, entry} ->
        {filename, Map.put(entry, :last_modified, last_modified)}
      end)

    %{entries: entries, last_modified: last_modified}
  end

  defp load_releases do
    Repo.all(
      from r in Release,
        join: p in assoc(r, :package),
        where: p.status == :active and is_nil(r.yanked_at),
        select: {p.name, type(r.version, :string), r.metadata}
    )
  end

  defp latest_updates do
    Repo.all(
      from r in Release,
        join: p in assoc(r, :package),
        select: {type(r.version, :string), r.updated_at, p.updated_at}
    )
    |> Enum.reduce(%{}, fn {version, release_updated, package_updated}, updates ->
      channel = if stable_version?(version), do: :stable, else: :dev

      updates
      |> put_latest(channel, release_updated)
      |> put_latest(channel, package_updated)
    end)
  end

  defp put_latest(updates, _channel, nil), do: updates

  defp put_latest(updates, channel, updated_at) do
    updated_at = DateTime.truncate(updated_at, :second)
    Map.update(updates, channel, updated_at, &latest(&1, updated_at))
  end

  defp latest(left, right) do
    if DateTime.compare(left, right) == :gt, do: left, else: right
  end

  defp build_raw_entries(releases) do
    repositories = build_repositories(releases)

    Enum.reduce(repositories, %{}, fn {basename, repository}, entries ->
      lua = render_lua(repository)
      json = Jason.encode!(%{repository: repository, commands: %{}, modules: %{}})
      zip = zip(basename, lua)

      entries
      |> Map.put(basename, %{body: lua, content_type: "text/x-lua"})
      |> Map.put(basename <> ".json", %{body: json, content_type: "application/json"})
      |> Map.put(basename <> ".zip", %{body: zip, content_type: "application/zip"})
    end)
  end

  defp build_repositories(releases) do
    empty = Map.new(["manifest" | Enum.map(@lua_versions, &"manifest-#{&1}")], &{&1, %{}})

    Enum.reduce(releases, empty, fn {package, version, metadata}, repositories ->
      constraint = lua_constraint(metadata)
      repositories = put_release(repositories, "manifest", package, version)

      Enum.reduce(@lua_versions, repositories, fn lua_version, acc ->
        if lua_compatible?(lua_version, constraint) do
          put_release(acc, "manifest-#{lua_version}", package, version)
        else
          acc
        end
      end)
    end)
  end

  defp stable_version?(version) do
    not Regex.match?(@dev_version, version)
  end

  defp put_release(repositories, basename, package, version) do
    repository = Map.fetch!(repositories, basename)
    versions = Map.get(repository, package, %{})
    repository = Map.put(repository, package, Map.put(versions, version, [%{arch: "rockspec"}]))
    Map.put(repositories, basename, repository)
  end

  defp lua_constraint(metadata) when is_map(metadata) do
    dependencies = Map.get(metadata, "dependencies") || Map.get(metadata, :dependencies)

    case lua_dependency_constraint(dependencies) do
      {:ok, constraint} -> constraint
      :none -> lua_field_constraint(metadata)
    end
  end

  defp lua_constraint(_metadata), do: nil

  defp lua_dependency_constraint(dependencies) when is_list(dependencies) do
    Enum.find_value(dependencies, :none, fn
      dependency when is_binary(dependency) ->
        case Regex.run(@dependency_pattern, String.trim(dependency)) do
          [_, name, constraint] ->
            if String.downcase(name) == "lua", do: {:ok, normalize_constraint(constraint)}

          _ ->
            nil
        end

      _ ->
        nil
    end)
  end

  defp lua_dependency_constraint(_dependencies), do: :none

  defp lua_field_constraint(metadata) do
    case Map.get(metadata, "lua") || Map.get(metadata, :lua) do
      value when is_binary(value) -> normalize_constraint(value)
      _ -> nil
    end
  end

  defp normalize_constraint(constraint) do
    case String.trim(constraint) do
      "" -> nil
      value -> value
    end
  end

  defp lua_compatible?(_lua_version, nil), do: true

  defp lua_compatible?(lua_version, constraint),
    do: DependencyConstraint.satisfies?(lua_version, constraint)

  defp next_last_modified(edited_at, _entries, nil) do
    edited_at || DateTime.utc_now() |> DateTime.truncate(:second)
  end

  defp next_last_modified(edited_at, entries, %{
         entries: previous_entries,
         last_modified: previous
       }) do
    cond do
      not is_nil(edited_at) and DateTime.compare(edited_at, previous) == :gt ->
        edited_at

      same_content?(entries, previous_entries) ->
        previous

      true ->
        DateTime.add(previous, 1, :second)
    end
  end

  defp same_content?(entries, previous_entries) do
    map_size(entries) == map_size(previous_entries) and
      Enum.all?(entries, fn
        {filename, %{body: body, content_type: content_type}} ->
          if String.ends_with?(filename, ".zip") do
            Map.has_key?(previous_entries, filename)
          else
            match?(
              %{body: ^body, content_type: ^content_type},
              Map.get(previous_entries, filename)
            )
          end
      end)
  end

  defp render_lua(repository) when map_size(repository) == 0 do
    "commands = {}\nmodules = {}\nrepository = {}\n"
  end

  defp render_lua(repository) do
    packages =
      repository
      |> Enum.sort_by(fn {name, _versions} -> name end)
      |> Enum.map(fn {name, versions} ->
        versions_body =
          versions
          |> Enum.sort_by(fn {version, _arches} -> version end)
          |> Enum.map(fn {version, _arches} ->
            [
              "      [",
              lua_string(version),
              "] = {\n",
              "         {\n",
              "            arch = \"rockspec\"\n",
              "         }\n",
              "      }"
            ]
          end)
          |> Enum.intersperse(",\n")

        ["   [", lua_string(name), "] = {\n", versions_body, "\n   }"]
      end)
      |> Enum.intersperse(",\n")

    [
      "commands = {}\n",
      "modules = {}\n",
      "repository = {\n",
      packages,
      "\n}\n"
    ]
    |> IO.iodata_to_binary()
  end

  defp lua_string(value) do
    [?", lua_escape(value), ?"]
  end

  defp lua_escape(<<>>), do: []
  defp lua_escape(<<?\\, rest::binary>>), do: ["\\\\", lua_escape(rest)]
  defp lua_escape(<<?", rest::binary>>), do: ["\\\"", lua_escape(rest)]

  defp lua_escape(<<byte, rest::binary>>) when byte < 32 or byte == 127 do
    digits = byte |> Integer.to_string() |> String.pad_leading(3, "0")
    ["\\", digits, lua_escape(rest)]
  end

  defp lua_escape(<<byte, rest::binary>>), do: [byte, lua_escape(rest)]

  defp zip(name, body) do
    {:ok, {_archive_name, archive}} =
      :zip.create(String.to_charlist(name), [{String.to_charlist(name), body}], [
        :memory,
        {:compress, :all}
      ])

    archive
  end
end
