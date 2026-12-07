-- ============================================================
-- SupplyChainIQ
-- Key Business Analysis Queries
-- MySQL 8.0+
-- ============================================================

USE supply_chain;


-- ============================================================
-- 1. PRODUCT PROFITABILITY
-- Revenue, COGS, Gross Profit and Margin
-- ============================================================

SELECT
    p.product_name,

    SUM(oi.quantity) AS units_sold,

    ROUND(
        SUM(oi.quantity * oi.unit_price),
        2
    ) AS revenue,

    ROUND(
        SUM(oi.quantity * p.unit_cost),
        2
    ) AS cogs,

    ROUND(
        SUM(oi.quantity * oi.unit_price)
        -
        SUM(oi.quantity * p.unit_cost),
        2
    ) AS gross_profit,

    ROUND(
        100 * (
            SUM(oi.quantity * oi.unit_price)
            -
            SUM(oi.quantity * p.unit_cost)
        )
        /
        NULLIF(
            SUM(oi.quantity * oi.unit_price),
            0
        ),
        2
    ) AS profit_margin

FROM order_items oi

JOIN orders o
    ON oi.order_id = o.order_id

JOIN products p
    ON oi.product_id = p.product_id

WHERE o.status = 'SHIPPED'

GROUP BY
    p.product_id,
    p.product_name

ORDER BY gross_profit DESC;


-- ============================================================
-- 2. SUPPLIER RELIABILITY
-- On-time delivery percentage
-- ============================================================

SELECT
    s.supplier_name,

    COUNT(po.po_id) AS total_orders,

    SUM(
        CASE
            WHEN po.received_date IS NOT NULL
            THEN 1
            ELSE 0
        END
    ) AS received_orders,

    SUM(
        CASE
            WHEN po.received_date IS NOT NULL
             AND po.received_date <= po.expected_date
            THEN 1
            ELSE 0
        END
    ) AS on_time_orders,

    ROUND(
        100 *
        SUM(
            CASE
                WHEN po.received_date IS NOT NULL
                 AND po.received_date <= po.expected_date
                THEN 1
                ELSE 0
            END
        )
        /
        NULLIF(
            SUM(
                CASE
                    WHEN po.received_date IS NOT NULL
                    THEN 1
                    ELSE 0
                END
            ),
            0
        ),
        2
    ) AS on_time_percentage

FROM suppliers s

LEFT JOIN purchase_orders po
    ON s.supplier_id = po.supplier_id

GROUP BY
    s.supplier_id,
    s.supplier_name

ORDER BY on_time_percentage DESC;


-- ============================================================
-- 3. SUPPLIER RANKING
-- Window Function: RANK() over a subquery
-- ============================================================

-- Inner subquery: on-time delivery percentage per supplier.
-- Outer query: rank suppliers by that percentage.
SELECT
    supplier_name,
    on_time_percentage,

    RANK() OVER (
        ORDER BY on_time_percentage DESC
    ) AS supplier_rank

FROM (

    SELECT
        s.supplier_id,
        s.supplier_name,

        ROUND(
            100 *
            SUM(
                CASE
                    WHEN po.received_date IS NOT NULL
                     AND po.received_date <= po.expected_date
                    THEN 1
                    ELSE 0
                END
            )
            /
            NULLIF(
                SUM(
                    CASE
                        WHEN po.received_date IS NOT NULL
                        THEN 1
                        ELSE 0
                    END
                ),
                0
            ),
            2
        ) AS on_time_percentage

    FROM suppliers s

    LEFT JOIN purchase_orders po
        ON s.supplier_id = po.supplier_id

    GROUP BY
        s.supplier_id,
        s.supplier_name

) AS supplier_performance

ORDER BY supplier_rank;



-- ============================================================
-- 4. MONTHLY REVENUE + RUNNING TOTAL
-- Window Function: SUM() OVER() over a subquery
-- ============================================================

-- Inner subquery: revenue per month from shipped orders.
-- Outer query: running total of that revenue, month by month.
SELECT
    sales_month,

    ROUND(
        monthly_revenue,
        2
    ) AS monthly_revenue,

    ROUND(
        SUM(monthly_revenue) OVER (
            ORDER BY sales_month
        ),
        2
    ) AS running_revenue

FROM (

    SELECT
        DATE_FORMAT(
            o.order_date,
            '%Y-%m'
        ) AS sales_month,

        SUM(
            oi.quantity * oi.unit_price
        ) AS monthly_revenue

    FROM orders o

    JOIN order_items oi
        ON o.order_id = oi.order_id

    WHERE o.status = 'SHIPPED'

    GROUP BY
        DATE_FORMAT(
            o.order_date,
            '%Y-%m'
        )

) AS monthly_sales

ORDER BY sales_month;



-- ============================================================
-- 5. TOP PRODUCT PER MONTH
-- Window Function: ROW_NUMBER() over nested subqueries
-- ============================================================

-- Innermost subquery: revenue per product per month.
-- Middle subquery: number the products 1, 2, 3... within each month by revenue.
-- Outer query: keep only number 1 in each month.
SELECT
    sales_month,
    product_name,
    ROUND(revenue, 2) AS revenue

FROM (

    SELECT
        sales_month,
        product_name,
        revenue,

        ROW_NUMBER() OVER (
            PARTITION BY sales_month
            ORDER BY revenue DESC
        ) AS product_rank

    FROM (

        SELECT
            DATE_FORMAT(
                o.order_date,
                '%Y-%m'
            ) AS sales_month,

            p.product_id,
            p.product_name,

            SUM(
                oi.quantity * oi.unit_price
            ) AS revenue

        FROM orders o

        JOIN order_items oi
            ON o.order_id = oi.order_id

        JOIN products p
            ON oi.product_id = p.product_id

        WHERE o.status = 'SHIPPED'

        GROUP BY
            DATE_FORMAT(
                o.order_date,
                '%Y-%m'
            ),
            p.product_id,
            p.product_name

    ) AS monthly_product_sales

) AS ranked_products

WHERE product_rank = 1

ORDER BY sales_month;



-- ============================================================
-- 6. 7-DAY ROLLING INVENTORY AVERAGE
-- Window Function: AVG() OVER() inside a subquery
-- ============================================================

-- Inner subquery: for each product and warehouse, average stock over
-- the current day and the 6 days before it.
-- Outer query: add product and warehouse names.
SELECT
    p.product_name,
    w.warehouse_name,
    i.snapshot_date,
    i.quantity_on_hand,

    ROUND(
        i.seven_day_average,
        2
    ) AS seven_day_average

FROM (

    SELECT
        product_id,
        warehouse_id,
        snapshot_date,
        quantity_on_hand,

        AVG(quantity_on_hand) OVER (
            PARTITION BY
                product_id,
                warehouse_id

            ORDER BY snapshot_date

            ROWS BETWEEN
                6 PRECEDING
                AND CURRENT ROW
        ) AS seven_day_average

    FROM inventory_snapshots

) AS i

JOIN products p
    ON i.product_id = p.product_id

JOIN warehouses w
    ON i.warehouse_id = w.warehouse_id

ORDER BY
    p.product_id,
    w.warehouse_id,
    i.snapshot_date

LIMIT 100;



-- ============================================================
-- 7. STOCKOUT ANALYSIS
-- ============================================================

SELECT
    p.product_name,
    w.warehouse_name,

    SUM(
        CASE
            WHEN i.quantity_on_hand = 0
            THEN 1
            ELSE 0
        END
    ) AS stockout_days,

    COUNT(*) AS total_snapshot_days,

    ROUND(
        100 *
        SUM(
            CASE
                WHEN i.quantity_on_hand = 0
                THEN 1
                ELSE 0
            END
        )
        /
        COUNT(*),
        2
    ) AS stockout_percentage

FROM inventory_snapshots i

JOIN products p
    ON i.product_id = p.product_id

JOIN warehouses w
    ON i.warehouse_id = w.warehouse_id

GROUP BY
    p.product_id,
    w.warehouse_id

ORDER BY stockout_percentage DESC;


-- ============================================================
-- 8. WAREHOUSE FULFILLMENT PERFORMANCE
-- ============================================================

SELECT
    w.warehouse_name,

    COUNT(o.order_id) AS shipped_orders,

    ROUND(
        AVG(
            DATEDIFF(
                o.ship_date,
                o.order_date
            )
        ),
        2
    ) AS avg_fulfillment_days,

    MIN(
        DATEDIFF(
            o.ship_date,
            o.order_date
        )
    ) AS fastest_fulfillment_days,

    MAX(
        DATEDIFF(
            o.ship_date,
            o.order_date
        )
    ) AS slowest_fulfillment_days

FROM orders o

JOIN warehouses w
    ON o.warehouse_id = w.warehouse_id

WHERE o.status = 'SHIPPED'
  AND o.ship_date IS NOT NULL

GROUP BY
    w.warehouse_id,
    w.warehouse_name

ORDER BY avg_fulfillment_days;


-- ============================================================
-- 9. SLOW-MOVING INVENTORY
-- ============================================================

-- Two subqueries joined to products:
--   ia = average stock held per product (from daily snapshots)
--   s  = units sold per product (shipped orders only)
-- A high stock-to-sales ratio means stock is not moving.
SELECT
    p.product_name,

    ROUND(
        ia.avg_inventory,
        2
    ) AS avg_inventory,

    COALESCE(
        s.units_sold,
        0
    ) AS units_sold,

    ROUND(
        ia.avg_inventory /
        NULLIF(s.units_sold, 0),
        2
    ) AS inventory_to_sales_ratio

FROM products p

JOIN (

    SELECT
        product_id,
        AVG(quantity_on_hand) AS avg_inventory

    FROM inventory_snapshots

    GROUP BY product_id

) AS ia
    ON p.product_id = ia.product_id

LEFT JOIN (

    SELECT
        oi.product_id,
        SUM(oi.quantity) AS units_sold

    FROM orders o

    JOIN order_items oi
        ON o.order_id = oi.order_id

    WHERE o.status = 'SHIPPED'

    GROUP BY oi.product_id

) AS s
    ON p.product_id = s.product_id

ORDER BY inventory_to_sales_ratio DESC;



-- ============================================================
-- 10. REORDER REQUIREMENTS
-- ============================================================

SELECT
    p.product_name,
    w.warehouse_name,

    i.quantity_on_hand,
    i.reorder_level,
    i.reorder_quantity,

    (
        i.reorder_level
        - i.quantity_on_hand
    ) AS units_below_threshold

FROM inventory i

JOIN products p
    ON i.product_id = p.product_id

JOIN warehouses w
    ON i.warehouse_id = w.warehouse_id

WHERE i.quantity_on_hand <= i.reorder_level

ORDER BY units_below_threshold DESC;


-- ============================================================
-- 11. CUSTOMER SEGMENTATION
-- ============================================================

SELECT
    c.customer_type,

    COUNT(DISTINCT c.customer_id)
        AS total_customers,

    COUNT(DISTINCT o.order_id)
        AS total_orders,

    SUM(oi.quantity)
        AS units_purchased,

    ROUND(
        SUM(
            oi.quantity * oi.unit_price
        ),
        2
    ) AS total_revenue,

    ROUND(
        SUM(
            oi.quantity * oi.unit_price
        )
        /
        NULLIF(
            COUNT(DISTINCT o.order_id),
            0
        ),
        2
    ) AS average_order_value

FROM customers c

JOIN orders o
    ON c.customer_id = o.customer_id

JOIN order_items oi
    ON o.order_id = oi.order_id

WHERE o.status = 'SHIPPED'

GROUP BY c.customer_type

ORDER BY total_revenue DESC;


-- ============================================================
-- 12. BOM COST EXPLOSION
-- Self-joins on product_components, one per BOM level
-- ============================================================

-- product_components links a parent product to the parts it needs.
-- Level 1 = direct components of product 1.
-- Level 2 = components of those components (quantities multiplied).
-- Level 3 = one level further down.
-- The current data is at most 2 levels deep; level 3 is included as headroom.
-- To support deeper BOMs, add another level with one more self-join.
SELECT
    parent.product_name AS finished_product,

    ROUND(
        SUM(
            bom.quantity_required
            * component.unit_cost
        ),
        2
    ) AS total_component_cost

FROM (

    -- Level 1: direct components
    SELECT
        l1.parent_product_id,
        l1.component_product_id,
        l1.quantity_required

    FROM product_components l1

    WHERE l1.parent_product_id = 1

    UNION ALL

    -- Level 2: components of level-1 components
    SELECT
        l1.parent_product_id,
        l2.component_product_id,
        l1.quantity_required * l2.quantity_required

    FROM product_components l1

    JOIN product_components l2
        ON l1.component_product_id = l2.parent_product_id

    WHERE l1.parent_product_id = 1

    UNION ALL

    -- Level 3: components of level-2 components
    SELECT
        l1.parent_product_id,
        l3.component_product_id,
        l1.quantity_required * l2.quantity_required * l3.quantity_required

    FROM product_components l1

    JOIN product_components l2
        ON l1.component_product_id = l2.parent_product_id

    JOIN product_components l3
        ON l2.component_product_id = l3.parent_product_id

    WHERE l1.parent_product_id = 1

) AS bom

JOIN products component
    ON bom.component_product_id
    = component.product_id

JOIN products parent
    ON bom.parent_product_id
    = parent.product_id

GROUP BY
    parent.product_id,
    parent.product_name;
