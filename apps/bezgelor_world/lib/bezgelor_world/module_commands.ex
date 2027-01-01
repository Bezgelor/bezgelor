defmodule BezgelorWorld.ModuleCommands do
  @moduledoc """
  The chat commands of the enabled server modules (`commands/0` and `command/3` of `Bezgelor.Module`): `/c word ...` for
  every player. A command of the server with the same word comes first, so a module cannot take one over
  (`BezgelorWorld.Handler.ClientChatHandler` asks here for a word it does not know).

  A module's command runs in the player's own connection, and gets a `Bezgelor.Module.Caller` with what it may need to
  know. A form for staff asks `Bezgelor.Module.Caller.can?/2`: that looks at the account's roles, as the server's own
  commands do, and writes the line to the admin audit log.
  """

  alias Bezgelor.Hooks
  alias Bezgelor.Module.Caller
  alias BezgelorDb.Authorization
  alias BezgelorWorld.{Inventory, ModuleChecks, PlayerCommands}
  alias BezgelorWorld.Group.Manager, as: GroupManager

  @equipped 0

  @doc "Is the word a module's command, and not one of the server's own?"
  @spec command?(String.t() | nil) :: boolean()
  def command?(nil), do: false

  def command?(word),
    do: Hooks.command?(word) and BezgelorWorld.CommandPermissions.required([word]) == :unknown

  @doc "The words of the modules' commands for the help line: `/c ruleset | /c other`."
  @spec help() :: String.t()
  def help, do: Enum.map_join(Hooks.commands(), fn {word, _help} -> " | /c #{word}" end)

  @doc "Run `/c word args` for the player of `session`: `{:ok, lines}`, or `:none` when no module has the word."
  @spec run(String.t(), [String.t()], map()) :: {:ok, [String.t()]} | :none
  def run(word, args, session) do
    if Hooks.command?(word),
      do: Hooks.command(word, args, caller(session, [word | args])),
      else: :none
  end

  @doc "The player of `session`, as a module's command is told of it. `parts` are the words typed, for the audit log."
  @spec caller(map(), [String.t()]) :: Caller.t()
  def caller(session, parts) do
    id = session[:character_id]
    character = session[:character] || %{}

    caller = %Caller{
      character_id: id,
      account_id: session[:account_id],
      realm_id: BezgelorCore.Realm.id(),
      name: session[:character_name] || Map.get(character, :name),
      level: Map.get(character, :level),
      group: if(is_integer(id), do: GroupManager.members(id), else: []),
      worn: fn -> worn(id) end,
      can?: fn key -> can?(session, parts, key) end
    }

    case snapshot(session) do
      {:ok, now} ->
        %{
          caller
          | in_world?: true,
            dead?: now.dead?,
            in_combat?: now.in_combat?,
            level: Map.get(now.character, :level) || caller.level
        }

      _ ->
        caller
    end
  end

  defp snapshot(session) do
    PlayerCommands.snapshot(session)
  catch
    :exit, _ -> {:error, :not_in_world}
  end

  defp worn(id) when is_integer(id) do
    for %{location: @equipped} = item <- Inventory.items(Inventory.load(id)), not bag?(item) do
      item |> ModuleChecks.facts() |> Map.put(:slot, item.index)
    end
  end

  defp worn(_id), do: []

  defp bag?(item), do: match?(%{info: %{bag?: true}}, item)

  # As the server's own commands: the development switch lets everything through and is not written down.
  defp can?(session, parts, key) do
    if Application.get_env(:bezgelor_world, :gm_commands_for_all, false) == true do
      true
    else
      allowed? = permission?(session[:account_id], key)

      Authorization.log_gm_command(session[:account_id], %{
        character_id: session[:character_id],
        character: session[:character_name],
        command: Enum.join(parts, " "),
        verb: hd(parts),
        args: tl(parts),
        permission: key,
        outcome: if(allowed?, do: "ran", else: "denied"),
        via: "module"
      })

      allowed?
    end
  end

  defp permission?(account_id, key) when is_integer(account_id) do
    Authorization.has_permission?(account_id, key)
  rescue
    _ -> false
  end

  defp permission?(_account_id, _key), do: false
end
