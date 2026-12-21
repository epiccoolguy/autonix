import { Router } from "express";
import { db } from "./db";

export const orders = Router();

orders.get("/v1/orders/:id", async (req, res) => {
  const order = await db.one("select * from orders where id = $1", [req.params.id]);
  res.json(order);
});

orders.post("/v1/orders", async (req, res) => {
  const { customerId, items } = req.body;
  const order = await db.one(
    "insert into orders (customer_id, items, status) values ($1, $2, 'open') returning *",
    [customerId, JSON.stringify(items)],
  );
  res.status(201).json(order);
});
