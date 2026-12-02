require 'minitest/autorun'
require 'minitest/spec'
require 'active_record'
require 'logger'
require 'stringio'
require 'lhm'
require 'trilogy'

describe Lhm::SqlRetry do
  before(:each) do
    @old_logger = Lhm.logger
    @logs = StringIO.new
    Lhm.logger = Logger.new(@logs)
  end

  after(:each) do
    Lhm.logger = @old_logger
  end

  describe '#default_retry_config' do
    it 'uses an effectively unbounded max elapsed time value accepted by retriable' do
      retry_config = Lhm::SqlRetry.new(nil).send(:default_retry_config)

      assert_equal Float::MAX, retry_config[:max_elapsed_time]
      assert_equal :ok, Retriable.retriable(retry_config.merge(tries: 1)) { :ok }
    end
  end

  describe '#retriable_trilogy_errors' do
    it 'only uses exception classes accepted by retriable' do
      sql_retry = Lhm::SqlRetry.new(nil)
      retry_errors = sql_retry.send(:retriable_trilogy_errors)
      retry_config = sql_retry.send(:default_retry_config).merge(on: retry_errors, tries: 1)

      retry_errors.each_key do |error_class|
        assert error_class.is_a?(Class), "#{error_class.inspect} is not a class"
        assert error_class <= Exception, "#{error_class.inspect} is not an exception class"
      end

      assert_equal :ok, Retriable.retriable(retry_config) { :ok }
    end

    it 'includes concrete trilogy connection error classes without using the ConnectionError module' do
      retry_errors = Lhm::SqlRetry.new(nil).send(:retriable_trilogy_errors)

      refute_includes retry_errors.keys, Trilogy::ConnectionError
      assert_includes retry_errors.keys, Trilogy::BaseConnectionError
      assert_includes retry_errors.keys, Trilogy::TimeoutError
      assert_includes retry_errors.keys, Trilogy::ConnectionClosed
      assert_includes retry_errors.keys, Trilogy::SSLError
      assert_includes retry_errors.keys, Trilogy::SyscallError::ECONNRESET
    end

    it 'retries concrete trilogy connection and timeout errors through Retriable' do
      connection = Object.new
      def connection.active?; true; end

      retry_errors = Lhm::SqlRetry.new(connection).send(:retriable_trilogy_errors)
      sql_retry = Lhm::SqlRetry.new(connection, retry_options: { on: retry_errors, base_interval: 0, tries: 2 })

      retriable_exceptions = [
        Trilogy::BaseConnectionError.new('connection error'),
        Trilogy::TimeoutError.new('timeout'),
        Trilogy::EOFError.new('eof'),
        Trilogy::ConnectionClosed.new('closed'),
        Trilogy::SSLError.new('ssl'),
        Trilogy::SyscallError::ECONNRESET.new('reset'),
      ]

      retriable_exceptions.each do |exception|
        attempts = 0
        result = sql_retry.with_retries do
          attempts += 1
          raise exception if attempts == 1
          :recovered
        end

        assert_equal :recovered, result, "expected #{exception.class} to be retried"
        assert_equal 2, attempts, "expected 2 attempts for #{exception.class}"
      end
    end

    it 'does not retry non-connection trilogy query errors' do
      connection = Object.new
      def connection.active?; true; end

      retry_errors = Lhm::SqlRetry.new(connection).send(:retriable_trilogy_errors)
      sql_retry = Lhm::SqlRetry.new(connection, retry_options: { on: retry_errors, base_interval: 0, tries: 2 })

      attempts = 0
      assert_raises(Trilogy::QueryError) do
        sql_retry.with_retries do
          attempts += 1
          raise Trilogy::QueryError.new('syntax error')
        end
      end
      assert_equal 1, attempts
    end
  end
end
