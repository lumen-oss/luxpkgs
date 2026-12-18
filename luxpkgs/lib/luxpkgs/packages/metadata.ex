defmodule Luxpkgs.Packages.Metadata do
  @platform_labels %{
    "linux" => "Linux",
    "macosx" => "macOS",
    "windows" => "Windows",
    "unix" => "Unix"
  }

  @max_labels 6
  @max_label_length 24

  def read(nil), do: %{}
  def read(%{metadata: metadata}) when is_map(metadata), do: metadata
  def read(_release), do: %{}

  def lua(metadata) do
    case metadata["lua"] do
      lua when is_binary(lua) ->
        lua

      _ ->
        metadata
        |> Map.get("dependencies", [])
        |> List.wrap()
        |> Enum.find(&(is_binary(&1) and String.starts_with?(&1, "lua ")))
    end
  end

  def platforms(metadata) do
    metadata
    |> Map.get("platforms", [])
    |> List.wrap()
    |> Enum.filter(&(is_binary(&1) and String.valid?(&1)))
    |> Enum.reject(&String.starts_with?(&1, "!"))
    |> Enum.map(&platform_label/1)
  end

  def build(metadata) do
    case metadata["build_type"] do
      "builtin" -> nil
      build when is_binary(build) -> build
      _ -> nil
    end
  end

  def labels(metadata) do
    metadata
    |> Map.get("labels", [])
    |> List.wrap()
    |> Enum.filter(&(is_binary(&1) and String.valid?(&1)))
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(@max_labels)
    |> Enum.map(&truncate_label/1)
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

  defp platform_label(platform), do: Map.get(@platform_labels, platform, platform)

  defp truncate_label(label) do
    if String.length(label) > @max_label_length do
      String.slice(label, 0, @max_label_length - 3) <> "..."
    else
      label
    end
  end
end
