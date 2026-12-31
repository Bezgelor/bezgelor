defmodule BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow do
  @moduledoc """
  ServerStoryPanelCustomShow (0x075B): a story panel (the StoryPanel add-on, `StoryPanelDialog_Show`) with a
  LocalizedText line of the server's choosing, for text that has no StoryPanel row (NexusForever
  `StoryBuilder.SendStoryPanelCustom`). The Urgent window is the centre-screen warning of a dungeon boss
  (StoryPanel 2073 "King Honeygrave summons swarms from the nearby hives ...": Urgent, 5 s).

  Layout (`docs/community/protocol/families/quests-story.md`, NexusForever's model):

    * a StoryMessage: `text_id` uint32 (a LocalizedText id), `random_text_line_id` uint32, the actor
      count (8 bits) and the actors. A `$(creature=id)` token names its creature itself; a named token
      (`$(Beacon_Target.name)`) takes the actor of that token name (`:actors`). Three kinds are written, each after its
      StoryTextSourceType (3 bits) and before its TokenReplacementValue uint32 and TokenName string:
      `player_actor/2`, NexusForever's PlayerActor (3; the client's Struct_140080d70): unit id uint32, name wstring,
      level uint32, gender 2, race 5, class 5, faction 14, path 3, title 14 bits; `unit_actor/2`, NexusForever's
      CreatureUnitActor (4; Struct_140080e80): unit id uint32, Creature2 id 18 bits; and `number/2`, for a token that is a
      count (`$c(count)`), its CreatureActor (0) without a creature: Creature2 id 18 bits.
    * `sound_context_event_id` uint32, `panel_type` uint32 (StoryPanelType, as StoryPanel's
      `windowTypeId`: 1 Default, 2 Low, 3 Center, 4 FullScreen, 5 Whiteout, 6 Urgent,
      7 FullScreenBlackNoFlash, 8 Informational), `duration_ms` uint32, `style` uint32
      (StoryPanelStyle: 0 Default, 1 Paper, 2 Electronic, 3 Eldan, 4 Arcane, 5 Natural, 6 Exile, 7 Dominion).

  `panel_type` may be the number or its name (`:urgent`, `:center`, ...).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @types %{
    default: 1,
    low: 2,
    center: 3,
    full_screen: 4,
    whiteout: 5,
    urgent: 6,
    full_screen_black_no_flash: 7,
    informational: 8
  }

  @type t :: %__MODULE__{}

  defstruct text_id: 0,
            random_text_line_id: 0,
            sound_context_event_id: 0,
            panel_type: 6,
            duration_ms: 5_000,
            style: 0,
            actors: []

  @doc "A panel of `type` (a name or a number) showing LocalizedText `text_id`; options `:duration_ms`, `:style`, `:actors`."
  @spec new(atom() | non_neg_integer(), non_neg_integer(), keyword()) :: t()
  def new(type, text_id, opts \\ []) do
    %__MODULE__{
      text_id: text_id,
      panel_type: panel_type(type),
      duration_ms: Keyword.get(opts, :duration_ms, 5_000),
      style: Keyword.get(opts, :style, 0),
      actors: Keyword.get(opts, :actors, [])
    }
  end

  @doc """
  A player actor for the token `token` (the name inside `$(...)` before the dot): from a script's view of the player
  (`BezgelorWorld.Script.Context.player/2`: guid, name, level, race, class, faction, path). Gender and title are not in
  that view and go as 0.
  """
  @spec player_actor(map(), String.t()) :: map()
  def player_actor(player, token) do
    %{
      unit_id: player.guid,
      name: Map.get(player, :name) || "",
      level: num(Map.get(player, :level)),
      race: num(Map.get(player, :race)),
      class: num(Map.get(player, :class)),
      faction: num(Map.get(player, :faction)),
      path: num(Map.get(player, :path)),
      token: token
    }
  end

  @doc """
  A number for the token `token` (`$c(count)`: "Dataset Loading in 3."): an actor that names nobody, with the number as
  its TokenReplacementValue.
  """
  @spec number(String.t(), non_neg_integer()) :: map()
  def number(token, n), do: %{number: n, token: token}

  @doc """
  An actor for the token `token` that is a unit of the world, from a script's view of it (its guid and Creature2 id). The
  client names the unit, and the creature when it does not have the unit.
  """
  @spec unit_actor(map(), String.t()) :: map()
  def unit_actor(%{guid: guid, creature_id: creature_id}, token),
    do: %{unit_id: guid, creature_id: creature_id, token: token}

  defp num(n) when is_integer(n) and n >= 0, do: n
  defp num(_), do: 0

  @doc "A StoryPanelType by name (`:urgent`, `:center`, ...), or a number as it is."
  @spec panel_type(atom() | non_neg_integer()) :: non_neg_integer()
  def panel_type(type) when is_integer(type), do: type
  def panel_type(type) when is_map_key(@types, type), do: Map.fetch!(@types, type)

  def panel_type(type),
    do:
      raise(
        ArgumentError,
        "unknown story panel type #{inspect(type)}, expected one of #{inspect(Map.keys(@types))}"
      )

  @doc "The StoryPanelType names and their numbers."
  @spec types() :: %{atom() => non_neg_integer()}
  def types, do: @types

  @impl true
  def opcode, do: :server_story_panel_custom_show

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.text_id, 32)
     |> PacketWriter.write_bits(p.random_text_line_id, 32)
     |> write_actors(p.actors)
     |> PacketWriter.write_bits(p.sound_context_event_id, 32)
     |> PacketWriter.write_bits(panel_type(p.panel_type), 32)
     |> PacketWriter.write_bits(p.duration_ms, 32)
     |> PacketWriter.write_bits(p.style, 32)}
  end

  @doc "A StoryMessage's actors: their count (8 bits) and each (`player_actor/2`)."
  def write_actors(writer, actors) do
    writer = PacketWriter.write_bits(writer, length(actors), 8)
    Enum.reduce(actors, writer, &write_actor(&2, &1))
  end

  # (the union's case 0, a Creature2 id: none)
  defp write_actor(writer, %{number: n, token: token}) do
    writer
    |> PacketWriter.write_bits(0, 3)
    |> PacketWriter.write_bits(0, 18)
    |> PacketWriter.write_bits(n, 32)
    |> PacketWriter.write_string(token)
  end

  defp write_actor(writer, %{creature_id: creature_id} = a) do
    writer
    |> PacketWriter.write_bits(4, 3)
    |> PacketWriter.write_bits(a.unit_id, 32)
    |> PacketWriter.write_bits(creature_id, 18)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_string(a.token)
  end

  defp write_actor(writer, a) do
    writer
    |> PacketWriter.write_bits(3, 3)
    |> PacketWriter.write_bits(a.unit_id, 32)
    |> PacketWriter.write_character_name(a.name)
    |> PacketWriter.write_bits(a.level, 32)
    |> PacketWriter.write_bits(0, 2)
    |> PacketWriter.write_bits(a.race, 5)
    |> PacketWriter.write_bits(a.class, 5)
    |> PacketWriter.write_bits(a.faction, 14)
    |> PacketWriter.write_bits(a.path, 3)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_string(a.token)
  end
end
