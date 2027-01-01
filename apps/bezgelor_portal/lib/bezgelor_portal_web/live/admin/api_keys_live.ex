defmodule BezgelorPortalWeb.Admin.ApiKeysLive do
  @moduledoc """
  Admin LiveView for API keys (`BezgelorDb.ApiKeys`, docs/design/api-keys.md): make one for a program, see what each
  may do and when it was last used, replace and revoke. A new key is shown once, on this page only. Every action is
  audit logged, never with the key.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{ApiKeys, Authorization}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "API Keys", choices: ApiKeys.permissions(), new_key: nil)
     |> assign(form: filled(%{"per_minute" => "60"}))
     |> refresh(), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  defp refresh(socket), do: assign(socket, keys: ApiKeys.list(), now: DateTime.utc_now())

  # The fields as they were typed: the last day is a date here and a time in the table.
  defp filled(params, errors \\ []), do: to_form(params, as: :key, errors: errors)

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div>
        <h1 class="text-2xl font-bold">API Keys</h1>
        <p class="text-base-content/70">
          A program of somebody else reads this server's data with a key of its own. Give each program one, so that one
          can be revoked without the others.
        </p>
      </div>

      <div :if={@new_key} id="new-key" class="alert alert-warning flex-col items-start">
        <p class="font-semibold">Copy this key now. It is not shown again.</p>
        <code class="select-all break-all">{@new_key}</code>
        <p class="text-sm">Send it to the contact in a private way. Whoever has it can read what it may read.</p>
        <button id="hide-key" type="button" class="btn btn-sm" phx-click="hide_key">I have it</button>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">New key</h2>
          <.form for={@form} id="new-key-form" method="post" phx-change="check" phx-submit="make" class="space-y-4">
            <div class="grid gap-4 md:grid-cols-2">
              <.input field={@form[:name]} type="text" label="Program" maxlength="60" required />
              <.input field={@form[:contact]} type="text" label="Who to ask about it" maxlength="120" required />
              <.input field={@form[:per_minute]} type="number" label="Requests a minute" min="1" max="6000" required />
              <.input field={@form[:last_day]} type="date" label="Last day it works (empty: until revoked)" />
            </div>
            <fieldset>
              <legend class="font-semibold">What it may read</legend>
              <label :for={{key, text} <- @choices} class="flex items-center gap-2 py-1">
                <input
                  type="checkbox"
                  class="checkbox checkbox-sm"
                  name="key[permissions][]"
                  value={key}
                  checked={key in List.wrap(@form.params["permissions"])}
                />
                <span>{text} <code class="text-xs">{key}</code></span>
              </label>
              <p :for={{text, _} <- Keyword.get_values(@form.errors, :permissions)} class="text-error text-sm">{text}</p>
            </fieldset>
            <button type="submit" class="btn btn-primary">Make a key</button>
          </.form>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Keys</h2>
          <p class="text-sm text-base-content/70">
            What a key may do never changes. To change it, or to give a program a fresh key, replace it: both work until
            the old one is revoked.
          </p>
          <p :if={@keys == []} class="text-base-content/50">None</p>
          <div :if={@keys != []} class="overflow-x-auto">
            <table id="api-keys" class="table table-sm">
              <thead>
                <tr>
                  <th>Program</th>
                  <th>Contact</th>
                  <th>May read</th>
                  <th>A minute</th>
                  <th>Made</th>
                  <th>Last used</th>
                  <th>State</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={key <- @keys} id={"key-#{key.id}"}>
                  <td>{key.name}</td>
                  <td>{key.contact}</td>
                  <td>{Enum.join(key.permissions, ", ")}</td>
                  <td>{key.per_minute}</td>
                  <td>{time(key.inserted_at)}</td>
                  <td>{time(key.last_used_at)}</td>
                  <td>{state(key, @now)}</td>
                  <td class="text-right whitespace-nowrap">
                    <button
                      :if={key.revoked_at == nil}
                      type="button"
                      class="btn btn-ghost btn-xs"
                      phx-click="replace"
                      phx-value-id={key.id}
                    >
                      Replace
                    </button>
                    <button
                      :if={key.revoked_at == nil}
                      type="button"
                      class="btn btn-ghost btn-xs text-error"
                      phx-click="revoke"
                      phx-value-id={key.id}
                      data-confirm={"Revoke the key of #{key.name}? It stops working at once."}
                    >
                      Revoke
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("check", %{"key" => params}, socket),
    do: {:noreply, assign(socket, form: filled(params))}

  def handle_event("hide_key", _params, socket), do: {:noreply, assign(socket, new_key: nil)}

  def handle_event("make", %{"key" => params}, socket) do
    with {:ok, expires_at} <- end_of(params["last_day"]),
         attrs =
           params
           |> Map.take(~w(name contact permissions per_minute))
           |> Map.put("expires_at", expires_at),
         {:ok, row, key} <- ApiKeys.issue(attrs, socket.assigns.current_account.id) do
      log(socket, "api_keys.make", row)

      {:noreply,
       socket |> assign(new_key: key, form: filled(%{"per_minute" => "60"})) |> refresh()}
    else
      :error ->
        {:noreply, assign(socket, form: filled(params, last_day: {"is not a date", []}))}

      {:error, %Ecto.Changeset{errors: errors}} ->
        errors =
          Enum.map(errors, fn {field, error} ->
            {if(field == :expires_at, do: :last_day, else: field), error}
          end)

        {:noreply, assign(socket, form: filled(params, errors))}
    end
  end

  def handle_event("replace", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         {:ok, row, key} <- ApiKeys.replace(id, socket.assigns.current_account.id) do
      log(socket, "api_keys.replace", row, %{old_key_id: id})
      {:noreply, socket |> assign(new_key: key) |> refresh()}
    else
      _ -> {:noreply, socket |> put_flash(:error, "That key cannot be replaced") |> refresh()}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         {:ok, row} <- ApiKeys.revoke(id) do
      log(socket, "api_keys.revoke", row)
      {:noreply, socket |> put_flash(:info, "Key revoked") |> refresh()}
    else
      _ -> {:noreply, socket |> put_flash(:error, "That key is gone already") |> refresh()}
    end
  end

  defp log(socket, action, row, more \\ %{}) do
    details =
      Map.merge(%{name: row.name, permissions: row.permissions, expires_at: row.expires_at}, more)

    Authorization.log_action(socket.assigns.current_account, action, "api_key", row.id, details)
  end

  # The key works through its last day (UTC).
  defp end_of(day) when day in [nil, ""], do: {:ok, nil}

  defp end_of(day) do
    case Date.from_iso8601(day) do
      {:ok, date} -> {:ok, DateTime.new!(Date.add(date, 1), ~T[00:00:00])}
      _ -> :error
    end
  end

  defp state(%{revoked_at: %DateTime{} = at}, _now), do: "Revoked #{time(at)}"
  defp state(%{expires_at: nil}, _now), do: "Works"

  defp state(%{expires_at: at}, now),
    do: if(DateTime.after?(at, now), do: "Works until #{time(at)}", else: "Expired #{time(at)}")

  defp time(nil), do: "never"
  defp time(at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end
