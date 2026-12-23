defmodule Luxpkgs.Packages.Labels do
  @moduledoc """
  Normalizes package labels from rockspec metadata.
  """

  @max_label_length 32
  @max_labels 10

  def normalize(labels) when is_list(labels) do
    labels
    |> Enum.reduce([], fn label, acc ->
      case normalize_label(label) do
        nil ->
          acc

        %{slug: slug} = entry ->
          if Enum.any?(acc, &(&1.slug == slug)), do: acc, else: [entry | acc]
      end
    end)
    |> Enum.reverse()
    |> Enum.take(@max_labels)
  end

  def normalize(_), do: []

  defp normalize_label(label) when is_binary(label) do
    name = String.trim(label)
    slug = slugify(name)
    {kind, remaining} = label_kind(name)

    if valid?(name) and valid?(slug) and valid_ecosystem_remaining?(kind, remaining) do
      %{name: name, slug: slug, kind: kind}
    end
  end

  defp normalize_label(_), do: nil

  defp label_kind(name) do
    case Regex.run(~r/^ecosystem:(.*)$/isu, name, capture: :all_but_first) do
      [remaining] -> {:ecosystem, String.trim(remaining)}
      nil -> {:generic, name}
    end
  end

  defp valid_ecosystem_remaining?(:generic, _remaining), do: true

  defp valid_ecosystem_remaining?(:ecosystem, remaining) do
    remaining != "" and slugify(remaining) != ""
  end

  defp valid?(value), do: value != "" and String.length(value) <= @max_label_length

  def slugify(name) when is_binary(name) do
    name
    |> String.downcase()
    |> String.replace(~r/[\s_]+/u, "-")
    |> String.replace(~r/[^\p{L}\p{N}-]+/u, "-")
    |> String.replace(~r/-+/u, "-")
    |> String.trim("-")
  end
end
