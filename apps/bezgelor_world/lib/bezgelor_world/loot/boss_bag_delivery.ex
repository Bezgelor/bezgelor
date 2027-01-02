defmodule BezgelorWorld.Loot.BossBagDelivery do
  @moduledoc """
  How a world boss's bag (`Loot.BossBags`) reaches whoever took part in the kill, once and in any case.

  Who is on the map gets it in the bags, as loot is given: the client is told at once and the character's writer stores
  it (`BezgelorDb.WriteBehind`), so a crowd at a boss waits for no database. It comes by mail

    * when the bags are full;
    * when the writer gave the bags' write up. It asks the write's receipt before every new try and before it gives up, so a
      write that was stored and only looked failed is no failure, and the mail is never a second bag;
    * when the player is not on the map: dead and on the way back from a Holo-Crypt, or gone. The mail is written by the
      character's writer too.

  The item of its own that a veteran dungeon's boss gives (`BezgelorWorld.Zone.Loot`) goes by mail the same way
  (`to_absent/3`) to who took part in its fight and is not in the zone.

  The log names the character, the boss's event and the kill for every bag, and says so when neither way worked: then
  the player is told as well, and the bag has to be given by hand.
  """

  require Logger

  alias BezgelorDb.{Characters, WriteBehind}
  alias BezgelorWorld.{Inventory, Mail, Social}

  @typedoc "The boss's name, with its public event and when that run of it began, or with the dungeon's world and instance."
  @type kill ::
          %{event_id: pos_integer(), name: String.t(), began: term()}
          | %{dungeon: {pos_integer(), integer()}, name: String.t()}
  @typedoc "Items; a drop of `BezgelorWorld.Loot.Roller` keeps the level it dropped with (its `attrs`)."
  @type items :: [{:item, pos_integer(), pos_integer()} | map()]

  @doc "`items` into the bags of a character who is on the map. Returns the packets for its client."
  @spec to_bags(integer(), kill(), items()) :: [struct()]
  def to_bags(character_id, kill, items) do
    Logger.info("[BossBag] #{who(character_id, kill)}: #{inspect(items)} into the bags",
      character_id: character_id
    )

    Enum.flat_map(items, fn {:item, item_id, count} = item ->
      gave_up = fn ->
        to_mail(character_id, kill, fn -> [item] end, "The bags did not take it.")
      end

      case add(character_id, item_id, count, gave_up) do
        {:ok, packets} ->
          packets

        {:error, reason} ->
          Logger.info(
            "[BossBag] #{who(character_id, kill)}: not into the bags (#{inspect(reason)}), by mail"
          )

          to_mail(character_id, kill, fn -> [item] end, "Your bags were full.")
          []
      end
    end)
  end

  @doc """
  The reward by mail to a character who is not on the map. `reward` gets the character as the database has it
  (`%{class: _, faction_id: _, level: _}`) and returns the items.
  """
  @spec to_absent(integer(), kill(), (map() -> items())) :: :ok
  def to_absent(character_id, kill, reward) do
    Logger.info("[BossBag] #{who(character_id, kill)}: not on the map, by mail",
      character_id: character_id
    )

    items = fn ->
      case Characters.get_character(character_id) do
        nil -> []
        character -> reward.(Map.take(character, [:class, :faction_id, :level]))
      end
    end

    to_mail(character_id, kill, items, "You were away when it fell.")
  end

  # (a failure to read the bags is one to put it there)
  defp add(character_id, item_id, count, gave_up) do
    Inventory.add_loot(character_id, item_id, count, :loot, %{}, on_dropped: gave_up)
  rescue
    error -> {:error, Exception.message(error)}
  catch
    :exit, reason -> {:error, reason}
  end

  # Never made on the spot, also when the bags' write was given up on the writer: a write of its own in the writer's
  # queue, with every try, the wait for a database that is out of reach, and the receipt of any other.
  defp to_mail(character_id, kill, items, why) do
    work = fn -> mail(character_id, kill, items.(), why) end

    told = fn
      {:error, reason} -> lost(character_id, kill, reason)
      _sent -> :ok
    end

    if WriteBehind.enabled?(),
      do: WriteBehind.confirm(character_id, "the bag of #{kill.name} by mail", work, told),
      else: told.(at_once(work))
  end

  # (with write-behind off, on the caller: the zone)
  defp at_once(work) do
    work.()
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp mail(character_id, kill, [], _why) do
    Logger.info("[BossBag] #{who(character_id, kill)}: nothing to send")
    {:ok, :nothing}
  end

  defp mail(character_id, kill, items, why) do
    Logger.info("[BossBag] #{who(character_id, kill)}: #{inspect(items)} by mail",
      character_id: character_id
    )

    {sender, boss, source} =
      if is_map_key(kill, :dungeon),
        do: {"Dungeon Boss", "this boss", "dungeon_boss"},
        else: {"World Boss", "this world boss", "world_boss"}

    with {:ok, _mail} <-
           Mail.send_system(character_id,
             sender: {:name, sender},
             subject: kill.name,
             message: "You took part in the kill of #{boss}. #{why} Here is your reward.",
             items: Enum.map(items, &attachment/1),
             source: source
           ),
         do: {:ok, :sent}
  end

  defp attachment({:item, item_id, count}), do: {item_id, count}

  defp attachment(%{item_id: item_id, count: count} = drop),
    do: drop |> Map.get(:attrs, %{}) |> Map.merge(%{item_id: item_id, quantity: count})

  defp lost(character_id, kill, reason) do
    Logger.error(
      "[BossBag] NOT DELIVERED: #{who(character_id, kill)}: #{inspect(reason, limit: 8)}. It has to be given by hand.",
      character_id: character_id
    )

    Social.system_message(
      character_id,
      "Your reward for #{kill.name} could not be stored. Please report it with /c bug: it can be given to you."
    )
  end

  defp who(character_id, %{dungeon: {world, instance}} = kill),
    do: "character #{character_id}, #{kill.name} (dungeon #{world}, instance #{instance})"

  defp who(character_id, kill),
    do: "character #{character_id}, #{kill.name} (event #{kill.event_id}, begun #{kill.began})"
end
