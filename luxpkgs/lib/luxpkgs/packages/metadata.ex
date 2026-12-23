defmodule Luxpkgs.Packages.Metadata do
  @platform_labels %{
    "linux" => "Linux",
    "macosx" => "macOS",
    "windows" => "Windows",
    "unix" => "Unix"
  }

  @max_labels 6
  @max_label_length 24
  @max_fact_length 80
  @max_dependency_length 120
  @max_platforms 8

  def read(nil), do: %{}
  def read(%{metadata: metadata}) when is_map(metadata), do: metadata
  def read(_release), do: %{}

  def lua(metadata) do
    bounded_string(metadata["lua"], @max_fact_length) ||
      metadata
      |> Map.get("dependencies", [])
      |> List.wrap()
      |> Enum.find_value(fn dependency ->
        if is_binary(dependency) and String.starts_with?(dependency, "lua ") do
          bounded_string(dependency, @max_dependency_length)
        end
      end)
  end

  def platforms(metadata) do
    metadata
    |> Map.get("platforms", [])
    |> List.wrap()
    |> Enum.reject(&(is_binary(&1) and String.starts_with?(&1, "!")))
    |> Enum.map(&bounded_string(Map.get(@platform_labels, &1, &1), @max_fact_length))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_platforms)
  end

  def build(metadata) do
    case metadata["build_type"] do
      "builtin" -> nil
      build -> bounded_string(build, @max_fact_length)
    end
  end

  def labels(metadata) do
    metadata
    |> Map.get("labels", [])
    |> List.wrap()
    |> Enum.map(&bounded_string(&1, @max_label_length))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(@max_labels)
  end

  def url(url) when is_binary(url) do
    if String.valid?(url) do
      case URI.new(url) do
        {:ok, %URI{scheme: scheme, host: host}}
        when scheme in ["http", "https"] and is_binary(host) and host != "" ->
          url

        _ ->
          nil
      end
    end
  end

  def url(_url), do: nil

  defp bounded_string(value, max_length) when is_binary(value) do
    if String.valid?(value) do
      case String.trim(value) do
        "" -> nil
        value -> truncate_text(value, max_length)
      end
    end
  end

  defp bounded_string(_value, _max_length), do: nil

  defp truncate_text(value, max_length) do
    if String.length(value) > max_length do
      String.slice(value, 0, max_length - 3) <> "..."
    else
      value
    end
  end
end
