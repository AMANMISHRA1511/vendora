"""PostgreSQL compatibility layer for the original Vedora SQL.

All writes use the same transaction-scoped advisory lock. This preserves the
original SQLite BEGIN IMMEDIATE serialization across server processes.
No database credentials are embedded here.
"""
import re
import psycopg
from psycopg.rows import dict_row

LOCK_ID = 1717058107

def translate(query):
    query = query.strip()
    ignore = query.upper().startswith('INSERT OR IGNORE ')
    if ignore:
        query = re.sub(r'^INSERT OR IGNORE\s+', 'INSERT ', query, flags=re.I)
    # The original application uses double quotes only for string literals.
    query = re.sub(r'"([^"]+)"', lambda m: "'" + m.group(1).replace("'", "''") + "'", query)
    # PostgreSQL reserves END; quote the lowercase slots column but leave
    # uppercase CASE ... END and all string literals untouched.
    query = re.sub(r"'(?:''|[^'])*'|\bend\b", lambda m: m.group(0) if m.group(0).startswith("'") else '"end"', query)
    query = query.replace('COLLATE NOCASE', '').replace('?', '%s')
    if query.upper().startswith('CREATE TABLE'):
        query = re.sub(r'\bINTEGER\b', 'BIGINT', query)
    if ignore:
        query = query.rstrip(';') + ' ON CONFLICT DO NOTHING'
    return query

class PgConnection:
    def __init__(self, dsn):
        self.connection = psycopg.connect(dsn, autocommit=True, row_factory=dict_row, connect_timeout=10)
    def execute(self, query, args=()):
        q = query.strip()
        if q.upper().startswith('PRAGMA'):
            return self.connection.execute('SELECT 1')
        if q.upper() == 'BEGIN IMMEDIATE':
            self.connection.execute('BEGIN')
            return self.connection.execute('SELECT pg_advisory_xact_lock(%s)', (LOCK_ID,))
        return self.connection.execute(translate(q), args)
    def executemany(self, query, args):
        cur = self.connection.cursor()
        cur.executemany(translate(query), args)
        return cur
    def executescript(self, script):
        self.connection.execute('BEGIN')
        try:
            self.connection.execute('SELECT pg_advisory_xact_lock(%s)', (LOCK_ID,))
            for statement in script.split(';'):
                if statement.strip():
                    self.execute(statement)
            for name in ('payments', 'messages', 'outbox'):
                self.connection.execute('ALTER TABLE ' + name + ' ADD COLUMN IF NOT EXISTS rowid BIGSERIAL')
            self.connection.execute('CREATE UNIQUE INDEX IF NOT EXISTS users_lower_email ON users(lower(email))')
            self.connection.execute('COMMIT')
        except Exception:
            self.connection.execute('ROLLBACK')
            raise
    def commit(self):
        if self.connection.info.transaction_status != psycopg.pq.TransactionStatus.IDLE:
            self.connection.execute('COMMIT')
    def rollback(self):
        if self.connection.info.transaction_status != psycopg.pq.TransactionStatus.IDLE:
            self.connection.execute('ROLLBACK')
    def close(self):
        self.connection.close()
