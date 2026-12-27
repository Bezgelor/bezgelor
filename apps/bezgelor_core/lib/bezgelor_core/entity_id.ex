defmodule BezgelorCore.EntityId do
  @moduledoc """
  Entity (unit) ids.

  WildStar unit ids are uint32 on the wire: ServerEntityCreate, ServerEntityCommand
  and every client packet that names a unit (target selection, casts, interaction)
  carry 32 bits. Server-side ids must therefore be the same 32-bit values, otherwise
  ids the client sends back never match server keys.

  Each entity type gets its own range so the type can be recovered from the id:

  | Type      | Range                     |
  |-----------|---------------------------|
  | player    | 0x2000_0000 + character id, or 0x3000_0000 + character id |
  | creature  | 0x4000_0000 + n           |
  | object    | 0x6000_0000 + n           |
  | vehicle   | 0x7000_0000 + n           |
  | corpse    | 0x8000_0000 + n           |

  Counters wrap within their range.

  ## A player has two ids, in turn

  A player's id is `0x2000_0000 + character id`, with bit 28 set or not. While the server runs, a
  login and a move in place (`BezgelorProtocol.Teleport`) keep it; a change of world (`next_player/1`),
  one into the same world too, takes the other one. The client's
  interface tells units apart by this id alone (`Unit:__eq`, WildStar64.exe 0x140662550), and the
  player's frame binds its buff bars to a unit when the player's unit is another one than
  before (UI/TargetFrame/TargetFrame.lua, `UnitFrames:OnFrame`). With one id for the whole session
  the bars stayed on the unit of the world left behind: no buff icon until the next login. In
  NexusForever a map numbers its own units (`BaseMap.AddEntity`), so a player is numbered anew there.

  `player/1` answers the id the character has now, wherever it is asked. Two ids and not a new one
  each time: a player who leaves an instance and comes straight back has the id the instance knew.
  After another way back it can be the other one: `BezgelorWorld.Zone.ReturningPlayer`.
  """

  import Bitwise

  @range_size 0x1000_0000

  @bases %{
    player: 0x2000_0000,
    creature: 0x4000_0000,
    object: 0x6000_0000,
    vehicle: 0x7000_0000,
    corpse: 0x8000_0000
  }

  # The bit that tells a player's two ids apart, and the table of the characters whose id has it set.
  @turn @range_size
  @types @bases
         |> Map.new(fn {type, base} -> {base, type} end)
         |> Map.put(@bases.player + @turn, :player)
  @turns __MODULE__.Turns

  @type entity_type :: :player | :creature | :object | :vehicle | :corpse
  @type t :: non_neg_integer()

  @doc false
  # The characters on their second id: made once by `BezgelorCore.Application`, and kept as long as the server runs.
  @spec init() :: :ok
  def init do
    if :ets.whereis(@turns) == :undefined,
      do: :ets.new(@turns, [:set, :public, :named_table, read_concurrency: true])

    :ok
  end

  @doc "The unit id player character `character_id` has now (see the moduledoc)."
  @spec player(non_neg_integer()) :: t()
  def player(character_id) when is_integer(character_id) and character_id > 0 do
    id = @bases.player + rem(character_id, @range_size)
    if second?(character_id), do: id ||| @turn, else: id
  end

  @doc """
  The player character changes worlds: gives it its other id and answers it. Call it when the unit in
  the world left behind is gone and before anything names the unit in the next one.
  """
  @spec next_player(non_neg_integer()) :: t()
  def next_player(character_id) when is_integer(character_id) and character_id > 0 do
    if second?(character_id),
      do: :ets.delete(@turns, character_id),
      else: :ets.insert(@turns, {character_id})

    player(character_id)
  end

  @doc "The character of a player's unit id, whichever of the two it is; nil for any other id."
  @spec character_id(term()) :: non_neg_integer() | nil
  def character_id(id) do
    if player?(id), do: id &&& @range_size - 1
  end

  @doc "The other one of a player's two unit ids; nil for any other id."
  @spec other(term()) :: t() | nil
  def other(id) do
    if player?(id), do: bxor(id, @turn)
  end

  defp second?(character_id),
    do: :ets.whereis(@turns) != :undefined and :ets.member(@turns, character_id)

  @doc "Unit id for the `counter`th entity of a non-player type (counter wraps)."
  @spec build(entity_type(), non_neg_integer()) :: t()
  def build(type, counter) when type != :player and is_integer(counter) and counter >= 0 do
    # Skip 0 within each range so no id equals a bare range base.
    Map.fetch!(@bases, type) + rem(counter, @range_size - 1) + 1
  end

  @doc "Entity type encoded in a unit id, or `:unknown`."
  @spec type(term()) :: entity_type() | :unknown
  def type(id) when is_integer(id) and id > 0 and id <= 0xFFFF_FFFF do
    base = id &&& bnot(@range_size - 1)
    Map.get(@types, base, :unknown)
  end

  def type(_), do: :unknown

  @doc "Is this a player unit id?"
  @spec player?(term()) :: boolean()
  def player?(id), do: type(id) == :player

  @doc "Is this a creature unit id?"
  @spec creature?(term()) :: boolean()
  def creature?(id), do: type(id) == :creature
end
