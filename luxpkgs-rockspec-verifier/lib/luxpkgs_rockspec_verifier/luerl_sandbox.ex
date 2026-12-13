defmodule LuxpkgsRockspecVerifier.LuerlSandbox do
  @moduledoc false

  require Record

  Record.defrecordp(
    :luerl,
    Record.extract(:luerl, from_lib: "luerl/include/luerl.hrl")
  )

  def empty_state do
    state = :luerl_heap.init()
    {globals, state} = :luerl_heap.alloc_table(state)
    luerl(state, g: globals)
  end
end
