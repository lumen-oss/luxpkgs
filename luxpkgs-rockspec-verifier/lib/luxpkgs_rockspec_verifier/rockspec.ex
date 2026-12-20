defmodule LuxpkgsRockspecVerifier.Rockspec do
  alias LuxpkgsRockspecVerifier.LuerlSandbox

  @execution_limits %{max_reductions: 750_000, max_time: 1_000, spawn_opts: [:link]}
  @max_string_bytes 8_192
  @max_list_items 100
  @max_name_bytes 128
  @max_version_bytes 64
  @max_memory_bytes 4 * 1024 * 1024
  @check_interval 10

  def verify(rockspec, attrs) do
    match?({:ok, _}, verify_with_metadata(rockspec, attrs))
  end

  def verify_with_metadata(rockspec, %{
        expected_name: expected_name,
        expected_version: expected_version
      })
      when is_binary(expected_name) and is_binary(expected_version) do
    if byte_size(expected_name) <= @max_name_bytes and
         byte_size(expected_version) <= @max_version_bytes and
         String.valid?(expected_name) and
         Regex.match?(~r/^[a-zA-Z0-9_\.\-]+$/, expected_name) do
      run(rockspec, fn state ->
        with :ok <- validate_format(state),
             :ok <- validate_identity(state, expected_name, expected_version),
             source when is_list(source) <- get_list(state, "source"),
             build when is_list(build) <- get_list(state, "build"),
             true <- valid_source?(source),
             true <- valid_build?(build) do
          {:ok, extract_metadata(state, build)}
        else
          _ -> :error
        end
      end)
    else
      :error
    end
  end

  def verify_with_metadata(_rockspec, _attrs), do: :error

  @doc """
  Less secure endpoint for extracting data out of a package (luarocks legacy support).
  """
  def parse(rockspec_text) do
    case run(rockspec_text, fn state ->
           with package when is_binary(package) <- get_string(state, "package"),
                version when is_binary(version) <- get_string(state, "version") do
             metadata = extract_metadata(state, get_list(state, "build") || [])

             {:ok,
              %{
                package: package,
                version: version,
                summary: metadata["summary"],
                description: metadata["detailed"],
                metadata: metadata
              }}
           else
             _ -> {:error}
           end
         end) do
      {:ok, _} = ok -> ok
      _ -> {:error}
    end
  end

  defp run(rockspec, after_run) do
    parent = self()

    {caller, ref} =
      spawn_monitor(fn ->
        reply =
          case :luerl_sandbox.run(rockspec, @execution_limits, LuerlSandbox.empty_state()) do
            {:ok, _, state} -> after_run.(state)
            _ -> :error
          end

        send(parent, {self(), reply})
      end)

    watcher = spawn(fn -> watch_memory(caller) end)

    try do
      receive do
        {^caller, reply} -> reply
        {:DOWN, ^ref, :process, ^caller, _reason} -> :error
      end
    after
      Process.exit(watcher, :kill)
      Process.exit(caller, :kill)
    end
  end

  defp watch_memory(caller) do
    Stream.interval(@check_interval)
    |> Enum.reduce_while(:ok, fn _tick, _acc ->
      case Process.info(caller, [:memory, :binary, :links]) do
        nil ->
          {:halt, :ok}

        info ->
          if over_memory_limit?(info) do
            kill_sandbox(caller, info)
            {:halt, :ok}
          else
            {:cont, :ok}
          end
      end
    end)
  end

  defp over_memory_limit?(info) do
    runner = linked_runner(info)

    memory_over_limit?(info) or
      (is_pid(runner) and
         memory_over_limit?(Process.info(runner, [:memory, :binary])))
  end

  defp kill_sandbox(caller, info) do
    if runner = linked_runner(info), do: Process.exit(runner, :kill)
    Process.exit(caller, :kill)
  end

  defp linked_runner(info) do
    case Keyword.get(info, :links, []) do
      [runner | _] when is_pid(runner) -> runner
      _ -> nil
    end
  end

  defp memory_over_limit?(nil), do: false

  defp memory_over_limit?(info) do
    heap = Keyword.fetch!(info, :memory)
    binaries = Enum.sum(for {_ref, size, _} <- Keyword.fetch!(info, :binary), do: size)
    heap + binaries >= @max_memory_bytes
  end

  defp validate_format(state) do
    case get_value(state, "rockspec_format") do
      "3.0" -> :ok
      _ -> :error
    end
  end

  defp validate_identity(state, expected_name, expected_version) do
    with true <- String.valid?(expected_version),
         {:ok, %Version{}} <- Version.parse(expected_version),
         ^expected_name <- get_value(state, "package"),
         ^expected_version <- get_value(state, "version") do
      :ok
    else
      _ -> :error
    end
  end

  defp valid_source?(source) do
    {has_tag_or_hash, has_git_url} =
      Enum.reduce(source, {false, false}, fn
        {tag_or_hash, _}, {_, has_url} when tag_or_hash in ["tag", "hash"] ->
          {true, has_url}

        {"url", "git+" <> _}, {has_tag, _} ->
          {has_tag, true}

        {"url", "git://" <> _}, {has_tag, _} ->
          {has_tag, true}

        _, acc ->
          acc
      end)

    has_url =
      has_git_url or
        Enum.any?(source, fn
          {"url", _} -> true
          _ -> false
        end)

    (has_tag_or_hash and has_git_url) or has_url
  end

  defp valid_build?(build) do
    Enum.any?(build, fn
      {"type", _} -> true
      _ -> false
    end)
  end

  defp extract_metadata(state, build) do
    description = get_value(state, "description")

    {summary, detailed, license, homepage, issues_url, labels} =
      case description do
        description when is_list(description) ->
          {
            get_string(description, "summary"),
            get_string(description, "detailed"),
            get_string(description, "license"),
            get_string(description, "homepage"),
            get_string(description, "issues_url"),
            description |> table_get("labels") |> string_list()
          }

        description when is_binary(description) ->
          {nil, string_or_nil(description), nil, nil, nil, []}

        _ ->
          {nil, nil, nil, nil, nil, []}
      end

    %{}
    |> put_if("summary", summary || get_string(state, "summary"))
    |> put_if("detailed", detailed || get_string(state, "description"))
    |> put_if("license", license)
    |> put_if("homepage", homepage)
    |> put_if("issues_url", issues_url)
    |> put_if("labels", labels)
    |> put_if("lua", get_string(state, "lua"))
    |> put_if("platforms", get_list(state, "supported_platforms") |> string_list())
    |> put_if("dependencies", get_list(state, "dependencies") |> string_list())
    |> put_if("build_dependencies", get_list(state, "build_dependencies") |> string_list())
    |> put_if(
      "external_dependencies",
      get_list(state, "external_dependencies") |> external_dependencies()
    )
    |> put_if("build_type", build |> table_get("type") |> string_or_nil())
  end

  defp get_value(state, field) do
    case Luerl.get_table_keys_dec(state, [field]) do
      {:ok, value, _} -> value
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp get_string(table, field) when is_list(table) do
    table |> table_get(field) |> string_or_nil()
  end

  defp get_string(state, field) do
    state |> get_value(field) |> string_or_nil()
  end

  defp get_list(state, field) do
    case get_value(state, field) do
      value when is_list(value) -> value
      _ -> nil
    end
  end

  defp table_get(table, key) when is_list(table) do
    case List.keyfind(table, key, 0) do
      {^key, value} -> value
      _ -> nil
    end
  end

  defp table_get(_table, _key), do: nil

  defp table_values(table) when is_list(table) do
    Enum.flat_map(table, fn
      {_key, value} -> [value]
      value -> [value]
    end)
  end

  defp table_values(_table), do: []

  defp string_list(value) when is_binary(value) do
    [string_or_nil(value)] |> Enum.reject(&is_nil/1)
  end

  defp string_list(value) when is_list(value) do
    value
    |> Enum.take(@max_list_items)
    |> table_values()
    |> Enum.flat_map(fn
      value when is_binary(value) -> [string_or_nil(value)]
      _ -> []
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp string_list(_value), do: []

  defp external_dependencies(value) when is_list(value) do
    value
    |> Enum.take(@max_list_items)
    |> Enum.flat_map(fn
      {name, props} when is_binary(name) ->
        case string_or_nil(name) do
          nil -> []
          name -> external_dependency(name, props)
        end

      _ ->
        []
    end)
  end

  defp external_dependencies(_value), do: []

  defp external_dependency(name, props) when is_list(props) do
    [
      %{"name" => name}
      |> put_if("header", props |> table_get("header") |> string_or_nil())
      |> put_if("library", props |> table_get("library") |> string_or_nil())
    ]
  end

  defp external_dependency(name, library) when is_binary(library) do
    case string_or_nil(library) do
      nil -> []
      library -> [%{"name" => name, "library" => library}]
    end
  end

  defp external_dependency(_name, _props), do: []

  defp string_or_nil(value) when is_binary(value) do
    if String.valid?(value) do
      case value |> String.trim() |> truncate() do
        "" -> nil
        value -> value
      end
    end
  end

  defp string_or_nil(_value), do: nil

  defp truncate(value) when byte_size(value) <= @max_string_bytes, do: value

  defp truncate(value) do
    value
    |> binary_part(0, @max_string_bytes)
    |> trim_incomplete_utf8()
    |> :binary.copy()
  end

  defp trim_incomplete_utf8(value) do
    if String.valid?(value) do
      value
    else
      trim_incomplete_utf8(binary_part(value, 0, byte_size(value) - 1))
    end
  end

  defp put_if(map, _key, nil), do: map
  defp put_if(map, _key, []), do: map
  defp put_if(map, key, value), do: Map.put(map, key, value)
end
