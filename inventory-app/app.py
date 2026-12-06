import os
import psycopg2
from flask import Flask, request, redirect, render_template_string

app = Flask(__name__)

def db():
    return psycopg2.connect(
        host=os.getenv("POSTGRESQL_HOST", "postgresql"),
        port=5432,
        dbname=os.environ["POSTGRESQL_DATABASE"],
        user=os.environ["POSTGRESQL_USER"],
        password=os.environ["POSTGRESQL_PASSWORD"],
        connect_timeout=5
    )

def initialize():
    with db() as conn:
        with conn.cursor() as cur:
            cur.execute("""
                CREATE TABLE IF NOT EXISTS inventory (
                    id BIGSERIAL PRIMARY KEY,
                    product_name TEXT NOT NULL,
                    quantity INTEGER NOT NULL DEFAULT 0,
                    created_at TIMESTAMPTZ DEFAULT NOW()
                )
            """)

@app.route("/healthz")
def health():
    return "OK", 200

@app.route("/", methods=["GET", "POST"])
def index():
    if request.method == "POST":
        name = request.form.get("name", "").strip()
        quantity = request.form.get("quantity", "0")

        if name:
            with db() as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        "INSERT INTO inventory (product_name, quantity) VALUES (%s, %s)",
                        (name, int(quantity))
                    )
        return redirect("/")

    with db() as conn:
        with conn.cursor() as cur:
            cur.execute("""
                SELECT id, product_name, quantity, created_at
                FROM inventory ORDER BY id DESC
            """)
            items = cur.fetchall()

    return render_template_string("""
    <!DOCTYPE html>
    <html>
    <head>
      <title>OpenShift Inventory</title>
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <style>
        body {font-family:Arial;background:#101827;color:#e5e7eb;
              max-width:850px;margin:50px auto;padding:20px}
        .panel {background:#1e293b;padding:24px;border-radius:12px}
        input,button {padding:12px;margin:6px;border-radius:6px;border:0}
        button {background:#2563eb;color:white;cursor:pointer}
        table {width:100%;margin-top:25px;border-collapse:collapse}
        td,th {padding:12px;border-bottom:1px solid #475569;text-align:left}
        .tag {color:#34d399}
      </style>
    </head>
    <body>
      <div class="panel">
        <h1>OpenShift Inventory</h1>
        <p class="tag">PostgreSQL Connected</p>
        <form method="POST">
          <input name="name" placeholder="Product name" required>
          <input name="quantity" type="number" min="0"
                 value="1" required>
          <button type="submit">Add Product</button>
        </form>
        <h2>Inventory Records</h2>
        <table>
          <tr><th>ID</th><th>Product</th><th>Quantity</th></tr>
          {% for item in items %}
          <tr>
            <td>{{ item[0] }}</td>
            <td>{{ item[1] }}</td>
            <td>{{ item[2] }}</td>
          </tr>
          {% endfor %}
        </table>
      </div>
    </body>
    </html>
    """, items=items)

if __name__ == "__main__":
    initialize()
    app.run(host="0.0.0.0", port=8080)

# GitHub webhook CI validation

# End-to-end automated GitOps validation
