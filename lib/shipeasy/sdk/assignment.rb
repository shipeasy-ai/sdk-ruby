# The return type of `universe(name).assign` — kept apart from the evaluator
# (eval.rb) because core's Shipeasy::Client hands back a not-enrolled
# Assignment when the experiments module is absent, and must not load the
# evaluator to do it. Pure data + the on-read exposure hook.
module Shipeasy
  module SDK
    module Eval
      # The result of `universe(name).assign(user)` — a unit's standing in a
      # universe (a mutual-exclusion pool, so it lands in at most one experiment).
      # Never raises: an un-enrolled unit still resolves `get` to the universe
      # defaults (or the caller's fallback). Reading is side-effect free — the
      # single exposure is logged once by assign() when the unit is enrolled.
      class Assignment
        # The experiment the unit landed in, or nil when not enrolled.
        attr_reader :name
        # The assigned variant/group name, or nil when not enrolled.
        attr_reader :group

        # +params+ is already merged (universeDefaults ⊕ variantOverride) when
        # enrolled; defaults-only (or {}) when not. +on_expose+ fires the single
        # exposure the first time an enrolled param is read (nil when not
        # enrolled — nothing to expose); deduped downstream.
        def initialize(name, group, params, on_expose = nil)
          @name      = name
          @group     = group
          @params    = params || {}
          @on_expose = on_expose
          @exposed   = false
        end

        # True iff the unit is enrolled in an experiment in this universe.
        # Reading it does NOT log an exposure (only +get+ of a param does).
        def enrolled?
          !@group.nil?
        end

        # Read a resolved param: the assigned variant's override, else the
        # universe default, else +fallback+. Works even when not enrolled (the
        # variant layer is absent, so you get universeDefault ?? fallback).
        # Looks up both string and symbol keys.
        #
        # Exposure is logged **on read** (spec step 7): the first enrolled read
        # fires the single exposure; pass +exposure: false+ to read without
        # logging (peek).
        def get(field, fallback = nil, exposure: true)
          if exposure && !@exposed && @on_expose
            @exposed = true
            @on_expose.call
          end
          if @params.key?(field)
            @params[field]
          elsif field.respond_to?(:to_s) && @params.key?(field.to_s)
            @params[field.to_s]
          elsif field.respond_to?(:to_sym) && @params.key?(field.to_sym)
            @params[field.to_sym]
          else
            fallback
          end
        end
      end
    end
  end
end
