defmodule BezgelorDb.InstanceNumberingTest do
  @moduledoc """
  Instance ids go on above the saved ones after a restart. A character that logged out in a residence is put back by
  its instance's id: numbered again from the start, the id named another player's home.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Instances

  @moduletag no_client_data: :database

  test "the instance a character logged out in is not numbered again" do
    before = Instances.max_instance_id()
    {_account, character} = account_with_character(%{})
    {:ok, _} = Instances.put_return(character.id, %{world_id: 51, position: {1.0, 2.0, 3.0}})
    assert Instances.max_instance_id() == before

    :ok = Instances.mark_logout(character.id, {1229, before + 7})
    assert Instances.max_instance_id() == before + 7

    :ok = Instances.clear_return(character.id)
    assert Instances.max_instance_id() == before
  end
end
