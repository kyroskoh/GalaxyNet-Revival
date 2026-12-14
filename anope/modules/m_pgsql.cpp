/*
 * m_pgsql - PostgreSQL for Anope 2.0's SQL modules (db_sql and others), next
 * to the MySQL and SQLite modules Anope ships. Part of the GalaxyNet revival:
 * services and services2 share their database through it (SERVICES_DB=pgsql).
 *
 * Queries run synchronously, as with m_sqlite: only one services process runs
 * at a time, and the queries are small. Queries written for MySQL (`name`
 * quoting) are translated: `name` becomes "name". Tables get a bigint "id"
 * primary key, a "timestamp" column and one column per field (bigint or text).
 *
 * module
 * {
 *	name = "m_pgsql"
 *	pgsql
 *	{
 *		name = "pgsql/main"
 *		database = "anope"
 *		server = "db"
 *		username = "anope"
 *		password = "..."
 *		port = 5432
 *	}
 * }
 */

/* RequiredLibraries: pq */

#include "module.h"
#include "modules/sql.h"
#include <postgresql/libpq-fe.h>

using namespace SQL;

class PgSQLResult : public Result
{
 public:
	PgSQLResult(unsigned int i, const Query &q, const Anope::string &fq, const Anope::string &err = "") : Result(i, q, fq, err) { }

	void AddRow(const std::map<Anope::string, Anope::string> &data)
	{
		this->entries.push_back(data);
	}
};

class PgSQLService : public Provider
{
	std::map<Anope::string, std::set<Anope::string> > active_schema;
	Anope::string conninfo;
	PGconn *conn;

	static Anope::string Quote(const Anope::string &v)
	{
		/* a libpq connection string value: 'value' with \ and ' escaped */
		Anope::string out = "'";
		for (unsigned i = 0; i < v.length(); ++i)
		{
			if (v[i] == '\\' || v[i] == '\'')
				out += '\\';
			out += v[i];
		}
		return out + "'";
	}

	bool Connected()
	{
		if (this->conn && PQstatus(this->conn) == CONNECTION_OK)
			return true;
		if (this->conn)
		{
			PQreset(this->conn);
			if (PQstatus(this->conn) == CONNECTION_OK)
			{
				Log(LOG_NORMAL, "pgsql") << "PostgreSQL: reconnected to " << this->name;
				return true;
			}
			return false;
		}
		this->conn = PQconnectdb(this->conninfo.c_str());
		return this->conn && PQstatus(this->conn) == CONNECTION_OK;
	}

	Anope::string Escape(const Anope::string &s)
	{
		std::vector<char> buf(s.length() * 2 + 1);
		int err = 0;
		PQescapeStringConn(this->conn, &buf[0], s.c_str(), s.length(), &err);
		return &buf[0];
	}

	/* MySQL-style `identifiers` become "identifiers", before the values go in */
	Anope::string BuildQuery(const Query &q)
	{
		Anope::string real_query = q.query;
		for (unsigned i = 0; i < real_query.length(); ++i)
			if (real_query[i] == '`')
				real_query[i] = '"';

		for (std::map<Anope::string, QueryData>::const_iterator it = q.parameters.begin(), it_end = q.parameters.end(); it != it_end; ++it)
			real_query = real_query.replace_all_cs("@" + it->first + "@", it->second.escape ? ("'" + this->Escape(it->second.data) + "'") : it->second.data);
		return real_query;
	}

 public:
	PgSQLService(Module *o, const Anope::string &n, const Anope::string &database, const Anope::string &server,
		const Anope::string &user, const Anope::string &pass, int port) : Provider(o, n), conn(NULL)
	{
		this->conninfo = "host=" + Quote(server) + " port=" + stringify(port) + " dbname=" + Quote(database)
			+ " user=" + Quote(user) + " password=" + Quote(pass) + " connect_timeout=5 application_name='anope'";
		if (!this->Connected())
		{
			Anope::string err = this->conn ? PQerrorMessage(this->conn) : "out of memory";
			throw SQL::Exception("Unable to connect to PostgreSQL service " + n + ": " + err.replace_all_cs("\n", " "));
		}
		PQclear(PQexec(this->conn, "SET client_min_messages = warning"));
	}

	~PgSQLService()
	{
		if (this->conn)
			PQfinish(this->conn);
	}

	void Run(Interface *i, const Query &query) anope_override
	{
		Result res = this->RunQuery(query);
		if (!res.GetError().empty())
			i->OnError(res);
		else
			i->OnResult(res);
	}

	Result RunQuery(const Query &query) anope_override
	{
		if (!this->Connected())
			return PgSQLResult(0, query, query.query, "not connected to PostgreSQL");

		Anope::string real_query = this->BuildQuery(query);
		PGresult *res = PQexec(this->conn, real_query.c_str());
		ExecStatusType st = PQresultStatus(res);
		if (st != PGRES_TUPLES_OK && st != PGRES_COMMAND_OK)
		{
			Anope::string err = PQresultErrorMessage(res);
			PQclear(res);
			return PgSQLResult(0, query, real_query, err.replace_all_cs("\n", " "));
		}

		PgSQLResult result(0, query, real_query);
		int rows = PQntuples(res), cols = PQnfields(res);
		for (int r = 0; r < rows; ++r)
		{
			std::map<Anope::string, Anope::string> items;
			for (int c = 0; c < cols; ++c)
				if (!PQgetisnull(res, r, c))
				{
					const char *v = PQgetvalue(res, r, c);
					if (v && *v)
						items[PQfname(res, c)] = v;
				}
			result.AddRow(items);
		}
		/* INSERT ... RETURNING "id": the id of the new row, as MySQL's insert id */
		int idcol = PQfnumber(res, "id");
		if (st == PGRES_TUPLES_OK && rows == 1 && idcol >= 0 && !PQgetisnull(res, 0, idcol))
			result.id = convertTo<unsigned int>(PQgetvalue(res, 0, idcol));
		PQclear(res);
		return result;
	}

	std::vector<Query> CreateTable(const Anope::string &table, const Data &data) anope_override
	{
		std::vector<Query> queries;
		std::set<Anope::string> &known_cols = this->active_schema[table];

		if (known_cols.empty())
		{
			Query q("SELECT column_name FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = @t@");
			q.SetValue("t", table);
			Result columns = this->RunQuery(q);
			for (int i = 0; i < columns.Rows(); ++i)
				known_cols.insert(columns.Get(i, "column_name"));
		}

		if (known_cols.empty())
		{
			Anope::string text = "CREATE TABLE IF NOT EXISTS \"" + table + "\" (\"id\" bigint PRIMARY KEY, \"timestamp\" timestamp DEFAULT CURRENT_TIMESTAMP";
			for (Data::Map::const_iterator it = data.data.begin(), it_end = data.data.end(); it != it_end; ++it)
			{
				known_cols.insert(it->first);
				text += ", \"" + it->first + "\" " + (data.GetType(it->first) == Serialize::Data::DT_INT ? "bigint" : "text");
			}
			text += ")";
			queries.push_back(text);
			queries.push_back("CREATE INDEX IF NOT EXISTS \"" + table + "_timestamp_idx\" ON \"" + table + "\" (\"timestamp\")");
		}
		else
			for (Data::Map::const_iterator it = data.data.begin(), it_end = data.data.end(); it != it_end; ++it)
			{
				if (known_cols.count(it->first) > 0)
					continue;
				known_cols.insert(it->first);
				queries.push_back("ALTER TABLE \"" + table + "\" ADD COLUMN IF NOT EXISTS \"" + it->first + "\" "
					+ (data.GetType(it->first) == Serialize::Data::DT_INT ? "bigint" : "text"));
			}

		return queries;
	}

	Query BuildInsert(const Anope::string &table, unsigned int id, Data &data) anope_override
	{
		/* Empty columns not present in the data set */
		const std::set<Anope::string> &known_cols = this->active_schema[table];
		for (std::set<Anope::string>::iterator it = known_cols.begin(), it_end = known_cols.end(); it != it_end; ++it)
			if (*it != "id" && *it != "timestamp" && data.data.count(*it) == 0)
				data[*it] << "";

		/* a new object (id 0) gets the next id; only one services process
		 * writes at a time, so MAX + 1 cannot clash */
		Anope::string idval = id > 0 ? stringify(id) : "(SELECT COALESCE(MAX(\"id\"), 0) + 1 FROM \"" + table + "\")";
		Anope::string text = "INSERT INTO \"" + table + "\" (\"id\"";
		for (Data::Map::const_iterator it = data.data.begin(), it_end = data.data.end(); it != it_end; ++it)
			text += ", \"" + it->first + "\"";
		text += ") VALUES (" + idval;
		for (Data::Map::const_iterator it = data.data.begin(), it_end = data.data.end(); it != it_end; ++it)
			text += ", @" + it->first + "@";
		text += ") ON CONFLICT (\"id\") DO UPDATE SET \"timestamp\" = CURRENT_TIMESTAMP";
		for (Data::Map::const_iterator it = data.data.begin(), it_end = data.data.end(); it != it_end; ++it)
			text += ", \"" + it->first + "\" = EXCLUDED.\"" + it->first + "\"";
		text += " RETURNING \"id\"";

		Query query(text);
		for (Data::Map::const_iterator it = data.data.begin(), it_end = data.data.end(); it != it_end; ++it)
		{
			Anope::string buf;
			*it->second >> buf;
			if (buf.empty())
				query.SetValue(it->first, "NULL", false);
			else
				query.SetValue(it->first, buf);
		}
		return query;
	}

	Query GetTables(const Anope::string &prefix) anope_override
	{
		Query q("SELECT table_name AS name FROM information_schema.tables WHERE table_schema = current_schema() AND table_name LIKE @p@");
		q.SetValue("p", prefix + "%");
		return q;
	}

	Anope::string FromUnixtime(time_t t) anope_override
	{
		return "to_timestamp(" + stringify(t) + ")";
	}
};

class ModulePgSQL : public Module
{
	std::map<Anope::string, PgSQLService *> services;

 public:
	ModulePgSQL(const Anope::string &modname, const Anope::string &creator) : Module(modname, creator, EXTRA | THIRD)
	{
		this->SetAuthor("galaxynet-revival");
		this->SetVersion("1.0");
	}

	~ModulePgSQL()
	{
		for (std::map<Anope::string, PgSQLService *>::iterator it = this->services.begin(); it != this->services.end(); ++it)
			delete it->second;
	}

	void OnReload(Configuration::Conf *conf) anope_override
	{
		Configuration::Block *config = conf->GetModule(this);

		for (std::map<Anope::string, PgSQLService *>::iterator it = this->services.begin(); it != this->services.end();)
		{
			const Anope::string cname = it->first;
			PgSQLService *s = it->second;
			++it;
			int i, num = config->CountBlock("pgsql");
			for (i = 0; i < num; ++i)
				if (config->GetBlock("pgsql", i)->Get<const Anope::string>("name", "pgsql/main") == cname)
					break;
			if (i == num)
			{
				Log(LOG_NORMAL, "pgsql") << "PostgreSQL: removing connection " << cname;
				delete s;
				this->services.erase(cname);
			}
		}

		for (int i = 0; i < config->CountBlock("pgsql"); ++i)
		{
			Configuration::Block *block = config->GetBlock("pgsql", i);
			const Anope::string connname = block->Get<const Anope::string>("name", "pgsql/main");
			if (this->services.count(connname))
				continue;
			try
			{
				PgSQLService *ss = new PgSQLService(this, connname,
					block->Get<const Anope::string>("database", "anope"), block->Get<const Anope::string>("server", "127.0.0.1"),
					block->Get<const Anope::string>("username", "anope"), block->Get<const Anope::string>("password"),
					block->Get<int>("port", "5432"));
				this->services[connname] = ss;
				Log(LOG_NORMAL, "pgsql") << "PostgreSQL: connected to " << connname << " (" << block->Get<const Anope::string>("server", "127.0.0.1") << ")";
			}
			catch (const SQL::Exception &ex)
			{
				Log(LOG_NORMAL, "pgsql") << "PostgreSQL: " << ex.GetReason();
			}
		}
	}
};

MODULE_INIT(ModulePgSQL)
