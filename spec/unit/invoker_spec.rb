require 'minitest/autorun'
require 'minitest/spec'
require 'active_record'
require 'logger'
require 'stringio'
require 'lhm'

describe Lhm::Invoker do
  before(:each) do
    @old_logger = Lhm.logger
    Lhm.logger = Logger.new(StringIO.new)
    @had_connection = Lhm.class_variable_defined?(:@@connection)
    @old_connection = Lhm.class_variable_get(:@@connection) if @had_connection
  end

  after(:each) do
    Lhm.logger = @old_logger
    if @had_connection
      Lhm.class_variable_set(:@@connection, @old_connection)
    elsif Lhm.class_variable_defined?(:@@connection)
      Lhm.remove_class_variable(:@@connection)
    end
  end

  describe '#triggers_still_exist?' do
    def build_invoker(connection)
      Lhm.setup(connection)
      origin = Lhm::Table.new('users')
      Lhm::Invoker.new(origin, Lhm.connection, atomic_switch: true)
    end

    it 'does not enable inner retries by default so Chunker verifier retries do not nest' do
      calls = []
      conn = Object.new
      conn.define_singleton_method(:select_values) do |sql, **kwargs|
        calls << [sql, kwargs]
        ['lhmt_ins_users', 'lhmt_upd_users', 'lhmt_del_users', 'other_trigger']
      end

      entangler = Struct.new(:expected_triggers).new(['lhmt_del_users', 'lhmt_ins_users', 'lhmt_upd_users'])
      invoker = build_invoker(conn)

      assert invoker.triggers_still_exist?(conn, entangler)
      assert_equal [["SHOW TRIGGERS LIKE '%users'", {}]], calls
    end

    it 'forwards retry options when should_retry is true' do
      calls = []
      conn = Object.new
      conn.define_singleton_method(:select_values) do |sql, **kwargs|
        calls << [sql, kwargs]
        ['lhmt_ins_users', 'lhmt_upd_users', 'lhmt_del_users']
      end

      entangler = Struct.new(:expected_triggers).new(['lhmt_del_users', 'lhmt_ins_users', 'lhmt_upd_users'])
      invoker = build_invoker(conn)

      assert invoker.triggers_still_exist?(conn, entangler, should_retry: true)
      assert_equal [["SHOW TRIGGERS LIKE '%users'", { should_retry: true, log_prefix: 'Invoker' }]], calls
    end
  end
end
