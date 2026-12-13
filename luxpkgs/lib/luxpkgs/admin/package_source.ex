defmodule Luxpkgs.Admin.PackageSource do
  @max_size 2 * 1024 * 1024
  @filename ~r/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/

  alias Luxpkgs.Packages.Release

  @doc """
  Largest source file that may be read, in bytes.
  """
  def max_size, do: @max_size

  @doc """
  Reads a release source file from the rockspec storage directory.

  Only files directly inside the configured storage directory are read.
  """
  def read(%Release{rockspec_path: path}) when is_binary(path) do
    if valid_name?(path) do
      read_file(Path.expand(path, storage_root()))
    else
      {:error, :missing_file}
    end
  end

  def read(_release), do: {:error, :missing_file}

  defp read_file(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular, size: size}} when size <= @max_size ->
        case File.read(path) do
          {:ok, content} ->
            {:ok, %{filename: Path.basename(path), kind: kind(path), content: content}}

          {:error, _reason} ->
            {:error, :missing_file}
        end

      {:ok, %File.Stat{type: :regular}} ->
        {:error, :too_large}

      _ ->
        {:error, :missing_file}
    end
  end

  defp valid_name?(path) do
    Regex.match?(@filename, path) and not String.contains?(path, "..")
  end

  defp storage_root do
    Application.get_env(:luxpkgs, :rockspec_storage)
    |> Path.expand()
  end

  defp kind(path) do
    case Path.extname(path) do
      ".toml" -> :lux_toml
      _ -> :rockspec
    end
  end
end
