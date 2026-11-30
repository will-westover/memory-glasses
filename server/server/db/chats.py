"""Chats and their messages."""

from datetime import datetime

import psycopg
from psycopg.types.json import Jsonb

from server.agent.citations import renumber


def list_chats(conn: psycopg.Connection, query: str | None = None, before=None, limit: int | None = None) -> list[dict]:
    """Return chats newest first, a page at a time, with a title and the latest answer; only those matching
    `query` if given, and only those updated before `before` if given."""
    rows = conn.execute(
        "select c.id, c.updated_at,"
        "       coalesce(c.title, (select content->>'text' from chat_message"
        "         where chat_id = c.id and role = 'user' order by created_at limit 1)),"
        "       (select coalesce(content->'answer'->>'answer', content->>'error') from chat_message"
        "         where chat_id = c.id and role = 'assistant' and (content ? 'answer' or content ? 'error')"
        "         order by created_at desc limit 1)"
        "  from chat c"
        " where exists (select 1 from chat_message where chat_id = c.id and role = 'user')"
        "   and (%(query)s::text is null or c.title ilike %(like)s or exists (select 1 from chat_message"
        "         where chat_id = c.id and role in ('user', 'assistant') and content::text ilike %(like)s))"
        "   and (%(before)s::timestamptz is null or c.updated_at < %(before)s::timestamptz)"
        " order by c.updated_at desc limit %(limit)s",
        {"query": query, "like": f"%{query}%" if query else None, "before": before, "limit": limit},
    )

    return [
        {"id": chat_id, "updated_at": updated_at, "title": title, "preview": renumber(preview or "", [], ())[0]}
        for chat_id, updated_at, title, preview in rows
    ]


def set_title(conn: psycopg.Connection, chat_id, title: str) -> None:
    """Give a chat its title."""
    conn.execute("update chat set title = %s where id = %s", (title, chat_id))


def chat_title(conn: psycopg.Connection, chat_id) -> str | None:
    """Return a chat's title, if it has one."""
    row = conn.execute("select title from chat where id = %s", (chat_id,)).fetchone()

    return row[0] if row else None


def turn_from(question: dict, replies: list[dict]) -> dict:
    """Work out one question's answer, sources, problem, calls, time and cost from the messages that followed it."""
    facts: dict = {fact["id"]: fact for fact in question["content"].get("facts", [])}
    answer, answered_at, problem = None, None, None

    for message in replies:
        content = message["content"]
        facts.update({fact["id"]: fact for fact in content.get("facts", [])})

        if "answer" in content:
            answer, answered_at = content["answer"], message["created_at"]

        if "error" in content:
            problem = content["error"]

    text, kept = renumber(answer["answer"], answer["sources"], facts) if answer else (None, [])
    sources = [
        {
            **facts[fact_id],
            "recording_id": facts[fact_id]["moment_id"],
            "at": datetime.fromisoformat(facts[fact_id]["at"]),
            "offset_seconds": float(facts[fact_id]["offset_seconds"]),
        }
        for fact_id in kept
    ]
    highlight = answer.get("highlight") if answer else None

    return {
        "id": question["id"],
        "asked_at": question["created_at"],
        "question": question["content"].get("text", ""),
        "answer": text,
        "found": answer["found"] if answer else None,
        "problem": problem if answer is None else None,
        "model_calls": sum(message["model_calls"] for message in replies),
        "seconds": (answered_at - question["created_at"]).total_seconds() if answered_at else None,
        "usd": sum(message["usd"] for message in replies),
        "sources": sources,
        "highlight": kept.index(highlight) if highlight in kept else None,
        "highlight_reason": answer.get("highlight_reason") if highlight in kept else None,
        "layout": (answer or {}).get("layout") or "text",
        "follow_ups": (answer or {}).get("follow_ups") or [],
        "next_steps": (answer or {}).get("next_steps") or [] if answer and not answer["found"] else [],
    }


def turns_from(messages: list[dict]) -> list[dict]:
    """Split a chat's messages, oldest first, into turns: each question and what followed it."""
    groups: list[tuple[dict, list]] = []

    for message in messages:
        if message["role"] == "user":
            groups.append((message, []))
        elif groups:
            groups[-1][1].append(message)

    return [turn_from(question, replies) for question, replies in groups]


def chat_turns(conn: psycopg.Connection, chat_id) -> list[dict] | None:
    """Return a chat's turns, oldest first, each with its sources; None if there is no such chat."""
    if not conn.execute("select 1 from chat where id = %s", (chat_id,)).fetchone():
        return None

    rows = conn.execute(
        "select m.id, m.created_at, m.role, m.content,"
        "       count(c.id) filter (where c.step not like 'embed%%'), coalesce(sum(c.usd), 0)"
        "  from chat_message m left join model_call c on c.chat_message_id = m.id"
        " where m.chat_id = %s group by m.id order by m.created_at, m.role <> 'user'",
        (chat_id,),
    ).fetchall()

    return turns_from(
        [
            {
                "id": chat_message_id,
                "created_at": created_at,
                "role": role,
                "content": content,
                "model_calls": calls,
                "usd": float(usd),
            }
            for chat_message_id, created_at, role, content, calls, usd in rows
        ]
    )


def new_chat(conn: psycopg.Connection):
    """Create an empty chat and return its id."""
    (chat_id,) = conn.execute("insert into chat default values returning id").fetchone()

    return chat_id


def save_messages(conn: psycopg.Connection, chat_id, messages: list[dict]):
    """Store messages as they were sent and received, linking each to the model calls that made it. Return the first id."""
    ids = []

    with conn.transaction():
        for message in messages:
            (chat_message_id,) = conn.execute(
                "insert into chat_message (chat_id, created_at, role, content) values (%s, %s, %s, %s) returning id",
                (chat_id, message["at"], message["role"], Jsonb(message["content"])),
            ).fetchone()
            ids.append(chat_message_id)

            if message.get("calls"):
                conn.execute(
                    "update model_call set chat_message_id = %s where id = any(%s)", (chat_message_id, message["calls"])
                )

        conn.execute("update chat set updated_at = now() where id = %s", (chat_id,))

    return ids[0]


def delete_chat(conn: psycopg.Connection, chat_id) -> bool:
    """Delete a chat and everything in it. Return whether it existed."""
    return conn.execute("delete from chat where id = %s", (chat_id,)).rowcount > 0
