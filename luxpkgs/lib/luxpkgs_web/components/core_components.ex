defmodule LuxpkgsWeb.CoreComponents do
  @moduledoc """
  Provides core UI components.

  At first glance, this module may seem daunting, but its goal is to provide
  core building blocks for your application, such as tables, forms, and
  inputs. The components consist mostly of markup and are well-documented
  with doc strings and declarative assigns. You may customize and style
  them in any way you want, based on your application growth and needs.

  The foundation for styling is Tailwind CSS, a utility-first CSS framework,
  augmented with daisyUI, a Tailwind CSS plugin that provides UI components
  and themes. Here are useful references:

    * [daisyUI](https://daisyui.com/docs/intro/) - a good place to get
      started and see the available components.

    * [Tailwind CSS](https://tailwindcss.com) - the foundational framework
      we build on. You will use it for layout, sizing, flexbox, grid, and
      spacing.

    * [Tabler icons](https://hex.pm/packages/tablerone) - see `icon/1` for usage.

    * [Phoenix.Component](https://hexdocs.pm/phoenix_live_view/Phoenix.Component.html) -
      the component system used by Phoenix. Some components, such as `<.link>`
      and `<.form>`, are defined there.

  """
  use Phoenix.Component
  use Gettext, backend: LuxpkgsWeb.Gettext

  alias Phoenix.LiveView.JS
  alias Luxpkgs.Constants

  @doc """
  Renders flash notices.

  A flash value may carry a title before the first pipe:
  `"Package hidden|busted-25 is hidden from the index."`. Without a title,
  the kind's default title is used. An explicit `title` attribute wins.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash kind={:info} phx-mounted={show("#flash")}>Welcome Back!</.flash>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil

  attr :kind, :atom,
    values: [:info, :success, :warning, :error],
    doc: "used for styling and flash lookup"

  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <.toast
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      kind={@kind}
      icon={flash_icon(@kind)}
      title={flash_title(@title, msg, @kind)}
      message={flash_message(@title, msg)}
      role={flash_role(@kind)}
      drain={@kind in [:info, :success]}
      clickable
      {@rest}
    />
    """
  end

  @doc """
  Renders the toast card shared by flash notices and the undo toast.
  """
  attr :id, :string, default: nil
  attr :kind, :atom, values: [:info, :success, :warning, :error, :primary], required: true
  attr :icon, :atom, required: true
  attr :title, :string, required: true
  attr :message, :any, required: true
  attr :role, :string, default: "status"
  attr :drain, :boolean, default: false
  attr :clickable, :boolean, default: false
  attr :close_click, :string, default: nil
  attr :rest, :global
  slot :actions

  def toast(assigns) do
    ~H"""
    <div
      id={@id}
      class={[
        "w-[330px] max-w-[calc(100vw-2rem)] rounded-box border border-base-300 bg-base-100 p-3 text-left shadow-[0_8px_22px_rgba(0,0,0,.25)]",
        @clickable && "cursor-pointer"
      ]}
      {@rest}
    >
      <div class="flex items-start gap-2.5">
        <div
          class={["flash-ring", @drain && "flash-ring--drain"]}
          style={"--flash-tint: var(--color-#{@kind})"}
        >
          <div class="flash-ring__inner">
            <.icon name={@icon} type={:outline} class="size-4 text-[var(--flash-tint)]" />
          </div>
        </div>

        <div class="min-w-0 flex-1 pt-0.5" role={@role} aria-atomic="true">
          <p class="font-mono text-[9.5px] font-semibold uppercase tracking-[0.14em] text-[var(--flash-tint)]">
            {@title}
          </p>
          <p class="mt-1 text-[13px] leading-[1.35] text-base-content">
            {@message}
          </p>
          {render_slot(@actions)}
        </div>

        <button
          type="button"
          phx-click={@close_click}
          class="mt-0.5 grid size-6 shrink-0 cursor-pointer place-items-center rounded text-base-content/50 transition-colors hover:bg-base-200 hover:text-base-content focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
          aria-label={gettext("Dismiss")}
        >
          <.icon name={:x} type={:outline} class="size-3.5" />
        </button>
      </div>
    </div>
    """
  end

  defp flash_icon(:info), do: :info_circle
  defp flash_icon(:success), do: :circle_check
  defp flash_icon(:warning), do: :alert_triangle
  defp flash_icon(:error), do: :alert_octagon

  defp flash_role(:error), do: "alert"
  defp flash_role(_kind), do: "status"

  defp flash_title(nil, msg, kind) when is_binary(msg) do
    case String.split(msg, "|", parts: 2) do
      [title, _body] when title != "" -> title
      _ -> default_flash_title(kind)
    end
  end

  defp flash_title(nil, _msg, kind), do: default_flash_title(kind)
  defp flash_title(title, _msg, _kind), do: title

  defp flash_message(nil, msg) when is_binary(msg) do
    case String.split(msg, "|", parts: 2) do
      [_title, body] -> body
      _ -> msg
    end
  end

  defp flash_message(_title, msg), do: msg

  defp default_flash_title(:info), do: gettext("Heads up")
  defp default_flash_title(:success), do: gettext("Done")
  defp default_flash_title(:warning), do: gettext("Action needed")
  defp default_flash_title(:error), do: gettext("Action failed")

  @doc """
  Renders a button with navigation support.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" variant="primary">Send!</.button>
      <.button navigate={~p"/"}>Home</.button>
  """
  attr :rest, :global, include: ~w(href navigate patch)
  attr :variant, :string, values: ~w(primary)
  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    variants = %{"primary" => "btn-primary", nil => "btn-primary btn-soft"}
    assigns = assign(assigns, :class, Map.fetch!(variants, assigns[:variant]))

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={["btn", @class]} {@rest}>
        {render_slot(@inner_block)}
      </.link>
      """
    else
      ~H"""
      <button class={["btn", @class]} {@rest}>
        {render_slot(@inner_block)}
      </button>
      """
    end
  end

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input
  for more information. Unsupported types, such as hidden and radio,
  are best written directly in your templates.

  ## Examples

      <.input field={@form[:email]} type="email" />
      <.input name="my-input" errors={["oh no!"]} />
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :class, :string,
    default: nil,
    doc: "the optional CSS class for the input element"

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               range search select tel text textarea time url week)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <fieldset class="fieldset mb-2">
      <label>
        <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
        <span class="fieldset-label">
          <input
            type="checkbox"
            id={@id}
            name={@name}
            value="true"
            checked={@checked}
            class={if @class, do: @class, else: "checkbox checkbox-sm"}
            {@rest}
          />{@label}
        </span>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </fieldset>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <fieldset class="fieldset mb-2">
      <label>
        <span :if={@label} class="fieldset-label mb-1">{@label}</span>
        <select
          id={@id}
          name={@name}
          class={["w-full select", @errors != [] && "select-error"]}
          multiple={@multiple}
          {@rest}
        >
          <option :if={@prompt} value="">{@prompt}</option>
          {Phoenix.HTML.Form.options_for_select(@options, @value)}
        </select>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </fieldset>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <fieldset class="fieldset mb-2">
      <label>
        <span :if={@label} class="fieldset-label mb-1">{@label}</span>
        <textarea
          id={@id}
          name={@name}
          class={["w-full textarea", @errors != [] && "textarea-error"]}
          {@rest}
        >{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </fieldset>
    """
  end

  # All other inputs text, datetime-local, url, password, etc. are handled here...
  def input(assigns) do
    ~H"""
    <fieldset class="fieldset mb-2">
      <label>
        <span :if={@label} class="fieldset-label mb-1">{@label}</span>
        <input
          type={@type}
          name={@name}
          id={@id}
          value={Phoenix.HTML.Form.normalize_value(@type, @value)}
          class={["w-full input", @errors != [] && "input-error"]}
          {@rest}
        />
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </fieldset>
    """
  end

  # Helper used by inputs to generate form errors
  defp error(assigns) do
    ~H"""
    <p class="mt-1.5 flex gap-2 items-center text-sm text-error">
      <.icon name={:exclamation_circle} type={:filled} class="size-5" />
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc """
  Renders a header with title.
  """
  attr :class, :string, default: nil

  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={[@actions != [] && "flex items-center justify-between gap-6", "pb-4", @class]}>
      <div>
        <h1 class="text-lg font-semibold leading-8">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="text-sm text-base-content/70">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc ~S"""
  Renders a table with generic styling.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
      </.table>
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"
  attr :row_click, :any, default: nil, doc: "the function for handling phx-click on each row"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <table class="table table-zebra">
      <thead>
        <tr>
          <th :for={col <- @col}>{col[:label]}</th>
          <th :if={@action != []}>
            <span class="sr-only">{gettext("Actions")}</span>
          </th>
        </tr>
      </thead>
      <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
        <tr :for={row <- @rows} id={@row_id && @row_id.(row)}>
          <td
            :for={col <- @col}
            phx-click={@row_click && @row_click.(row)}
            class={@row_click && "hover:cursor-pointer"}
          >
            {render_slot(col, @row_item.(row))}
          </td>
          <td :if={@action != []} class="w-0 font-semibold">
            <div class="flex gap-4">
              <%= for action <- @action do %>
                {render_slot(action, @row_item.(row))}
              <% end %>
            </div>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title">{@post.title}</:item>
        <:item title="Views">{@post.views}</:item>
      </.list>
  """
  slot :item, required: true do
    attr :title, :string, required: true
  end

  def list(assigns) do
    ~H"""
    <ul class="list">
      <li :for={item <- @item} class="list-row">
        <div>
          <div class="font-bold">{item.title}</div>
          <div>{render_slot(item)}</div>
        </div>
      </li>
    </ul>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  You can customize the size and colors of the icons by setting
  width, height, and background color classes.

  Icons are extracted from the `deps/heroicons` directory and bundled within
  your compiled app.css by the plugin in `assets/vendor/heroicons.js`.

  ## Examples

      <.icon name="hero-x-mark-solid" />
      <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
  """
  attr :name, :atom, required: true
  attr :type, :atom, required: true, values: [:filled, :outline]
  attr :id, :string
  attr :class, :string, default: "size-5"

  def icon(assigns) do
    name = assigns[:name]
    type = assigns[:type]

    icon_contents = Tablerone.icon(name, type)

    assigns =
      assign_new(assigns, :icon_contents, fn ->
        attrs =
          [id: assigns[:id], class: assigns[:class], "aria-hidden": "true", focusable: "false"]
          |> Phoenix.HTML.attributes_escape()
          |> Phoenix.HTML.safe_to_string()

        String.replace(icon_contents, ~r{<svg\n}, "<svg\n#{attrs}")
      end)

    ~H"""
    {Phoenix.HTML.raw(@icon_contents)}
    """
  end

  @doc """
  Renders the Luxpkgs logo SVG file

  ## Examples

      <.logo class="max-w-xs md:max-x-sm lg:max-x-md w-full h-auto" />
  """
  attr :class, :string, required: true

  def logo(assigns) do
    img_tag = "<img src=\"/images/logo.svg\" alt=\"Luxpkgs logo\" class=\"\" />"

    assigns =
      assign_new(assigns, :img_tag, fn ->
        class =
          [class: assigns[:class]]
          |> Phoenix.HTML.attributes_escape()
          |> Phoenix.HTML.safe_to_string()

        String.replace(img_tag, ~r{class=""}, class)
      end)

    ~H"""
    {Phoenix.HTML.raw(@img_tag)}
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition:
        {"transition-all ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all ease-in duration-200", "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    # When using gettext, we typically pass the strings we want
    # to translate as a static argument:
    #
    #     # Translate the number of files with plural rules
    #     dngettext("errors", "1 file", "%{count} files", count)
    #
    # However the error messages in our forms and APIs are generated
    # dynamically, so we need to translate them by calling Gettext
    # with our gettext backend as first argument. Translations are
    # available in the errors.po file (as we use the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(LuxpkgsWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(LuxpkgsWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end

  def footer(assigns) do
    current_year = DateTime.utc_now().year

    assigns =
      assigns
      |> assign(:copyright_year, current_year)
      |> assign(:org_name, Constants.luxpkgs_org())

    ~H"""
    <footer class="footer sm:footer-horizontal footer-center bg-base-300 text-base-content p-4">
      <aside>
        <p>
          Copyright &copy; {@copyright_year} - Licensed under {Constants.license()}. By {@org_name} 💜
        </p>
      </aside>
    </footer>
    """
  end

  def format_count(count) when is_integer(count) and count < 1_000, do: Integer.to_string(count)

  def format_count(count) when is_integer(count) do
    {unit, suffix} =
      cond do
        count >= 1_000_000_000 -> {1_000_000_000, "B"}
        count >= 1_000_000 -> {1_000_000, "M"}
        true -> {1_000, "K"}
      end

    text =
      if rem(count, unit) == 0 do
        Integer.to_string(div(count, unit))
      else
        :erlang.float_to_binary(count / unit, decimals: 1)
        |> String.trim_trailing("0")
        |> String.trim_trailing(".")
      end

    text <> suffix
  end
end
