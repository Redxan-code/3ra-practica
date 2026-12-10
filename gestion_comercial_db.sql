--
-- PostgreSQL database dump
--

\restrict NAMgNHFQ8AjacGgboar6050QnvVVX9gwI2Ou4paYjESJfMRoNX3oT5j8HPQJ5Fe

-- Dumped from database version 18.7
-- Dumped by pg_dump version 18.7

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: fn_calcular_total_venta(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_calcular_total_venta(p_id_venta integer) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_total NUMERIC(12,2);
BEGIN
    SELECT COALESCE(SUM(subtotal_linea), 0)
    INTO v_total
    FROM detalle_ventas
    WHERE id_venta = p_id_venta;

    RETURN v_total;
END;
$$;


ALTER FUNCTION public.fn_calcular_total_venta(p_id_venta integer) OWNER TO postgres;

--
-- Name: fn_margen_ganancia_producto(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_margen_ganancia_producto(p_id_producto integer) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_compra NUMERIC(10,2);
    v_venta NUMERIC(10,2);
    v_margen NUMERIC(6,2);
BEGIN
    SELECT precio_compra, precio_venta
    INTO v_compra, v_venta
    FROM productos
    WHERE id_producto = p_id_producto;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Producto ID % no encontrado.', p_id_producto;
    END IF;

    v_margen := ROUND(((v_venta - v_compra) / v_compra) * 100, 2);
    RETURN v_margen;
END;
$$;


ALTER FUNCTION public.fn_margen_ganancia_producto(p_id_producto integer) OWNER TO postgres;

--
-- Name: fn_obtener_stock_producto(character varying); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_obtener_stock_producto(p_codigo character varying) RETURNS integer
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_stock INT;
BEGIN
    SELECT stock_actual
    INTO v_stock
    FROM productos
    WHERE codigo = p_codigo;

    IF v_stock IS NULL THEN
        RAISE EXCEPTION 'El producto con c¢digo % no existe.', p_codigo;
    END IF;

    RETURN v_stock;
END;
$$;


ALTER FUNCTION public.fn_obtener_stock_producto(p_codigo character varying) OWNER TO postgres;

--
-- Name: fn_productos_bajo_stock(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_productos_bajo_stock() RETURNS TABLE(codigo_prod character varying, nombre_prod character varying, stock_disponible integer, stock_requerido integer, proveedor_nombre character varying)
    LANGUAGE plpgsql
    AS $$
BEGIN
    RETURN QUERY
    SELECT 
        p.codigo,
        p.nombre,
        p.stock_actual,
        p.stock_minimo,
        pr.razon_social
    FROM productos p
    INNER JOIN proveedores pr ON p.id_proveedor = pr.id_proveedor
    WHERE p.stock_actual <= p.stock_minimo
      AND p.estado = 'ACTIVO'
    ORDER BY p.stock_actual ASC;
END;
$$;


ALTER FUNCTION public.fn_productos_bajo_stock() OWNER TO postgres;

--
-- Name: fn_total_comprado_cliente(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_total_comprado_cliente(p_id_cliente integer) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_acumulado NUMERIC(12,2);
BEGIN
    SELECT COALESCE(SUM(total), 0.00)
    INTO v_acumulado
    FROM ventas
    WHERE id_cliente = p_id_cliente
      AND estado = 'COMPLETADA';

    RETURN v_acumulado;
END;
$$;


ALTER FUNCTION public.fn_total_comprado_cliente(p_id_cliente integer) OWNER TO postgres;

--
-- Name: sp_ajustar_precios_categoria(integer, numeric); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_ajustar_precios_categoria(IN p_id_categoria integer, IN p_porcentaje_incremento numeric)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_afectados INT;
BEGIN
    IF p_porcentaje_incremento <= -100 THEN
        RAISE EXCEPTION 'Porcentaje de ajuste inv lido.';
    END IF;

    UPDATE productos
    SET precio_venta = ROUND(precio_venta * (1 + (p_porcentaje_incremento / 100.0)), 2)
    WHERE id_categoria = p_id_categoria
      AND estado = 'ACTIVO';

    GET DIAGNOSTICS v_afectados = ROW_COUNT;
    RAISE NOTICE 'Se actualizaron % productos de la categor¡a %.', v_afectados, p_id_categoria;
END;
$$;


ALTER PROCEDURE public.sp_ajustar_precios_categoria(IN p_id_categoria integer, IN p_porcentaje_incremento numeric) OWNER TO postgres;

--
-- Name: sp_anular_venta(integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_anular_venta(IN p_id_venta integer)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_estado VARCHAR(15);
    rec RECORD;
BEGIN
    SELECT estado INTO v_estado FROM ventas WHERE id_venta = p_id_venta;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La venta ID % no existe.', p_id_venta;
    END IF;

    IF v_estado = 'ANULADA' THEN
        RAISE EXCEPTION 'La venta ID % ya se encuentra anulada.', p_id_venta;
    END IF;

    -- Devolver stock de cada detalle
    FOR rec IN SELECT id_producto, cantidad FROM detalle_ventas WHERE id_venta = p_id_venta LOOP
        UPDATE productos
        SET stock_actual = stock_actual + rec.cantidad
        WHERE id_producto = rec.id_producto;
    END LOOP;

    UPDATE ventas
    SET estado = 'ANULADA'
    WHERE id_venta = p_id_venta;

    RAISE NOTICE 'Venta ID % anulada y stock restaurado.', p_id_venta;
END;
$$;


ALTER PROCEDURE public.sp_anular_venta(IN p_id_venta integer) OWNER TO postgres;

--
-- Name: sp_reabastecer_inventario(integer, integer, numeric); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_reabastecer_inventario(IN p_id_producto integer, IN p_cantidad_ingreso integer, IN p_nuevo_precio_compra numeric DEFAULT NULL::numeric)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF p_cantidad_ingreso <= 0 THEN
        RAISE EXCEPTION 'La cantidad de ingreso debe ser mayor a cero.';
    END IF;

    UPDATE productos
    SET stock_actual = stock_actual + p_cantidad_ingreso,
        precio_compra = COALESCE(p_nuevo_precio_compra, precio_compra)
    WHERE id_producto = p_id_producto;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Producto con ID % no existe.', p_id_producto;
    END IF;

    RAISE NOTICE 'Inventario actualizado para producto ID % (+% unidades).', p_id_producto, p_cantidad_ingreso;
END;
$$;


ALTER PROCEDURE public.sp_reabastecer_inventario(IN p_id_producto integer, IN p_cantidad_ingreso integer, IN p_nuevo_precio_compra numeric) OWNER TO postgres;

--
-- Name: sp_registrar_cliente(character varying, character varying, character varying, character varying, character varying); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_registrar_cliente(IN p_ci_nit character varying, IN p_nombres character varying, IN p_apellidos character varying, IN p_telefono character varying, IN p_email character varying)
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM clientes WHERE ci_nit = p_ci_nit) THEN
        RAISE EXCEPTION 'Ya existe un cliente registrado con CI/NIT %.', p_ci_nit;
    END IF;

    INSERT INTO clientes (ci_nit, nombres, apellidos, telefono, email)
    VALUES (p_ci_nit, p_nombres, p_apellidos, p_telefono, p_email);

    RAISE NOTICE 'Cliente % % registrado correctamente.', p_nombres, p_apellidos;
END;
$$;


ALTER PROCEDURE public.sp_registrar_cliente(IN p_ci_nit character varying, IN p_nombres character varying, IN p_apellidos character varying, IN p_telefono character varying, IN p_email character varying) OWNER TO postgres;

--
-- Name: sp_registrar_venta_simple(character varying, integer, integer, integer, numeric); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_registrar_venta_simple(IN p_numero_factura character varying, IN p_id_cliente integer, IN p_id_producto integer, IN p_cantidad integer, IN p_descuento numeric DEFAULT 0)
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_precio NUMERIC(10,2);
    v_stock INT;
    v_id_venta INT;
    v_subtotal NUMERIC(12,2);
    v_total NUMERIC(12,2);
BEGIN
    SELECT precio_venta, stock_actual
    INTO v_precio, v_stock
    FROM productos
    WHERE id_producto = p_id_producto AND estado = 'ACTIVO';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Producto no disponible o inactivo.';
    END IF;

    IF v_stock < p_cantidad THEN
        RAISE EXCEPTION 'Stock insuficiente. Disponible: %, Solicitado: %', v_stock, p_cantidad;
    END IF;

    v_subtotal := v_precio * p_cantidad;
    v_total := v_subtotal - p_descuento;

    IF v_total < 0 THEN
        RAISE EXCEPTION 'El descuento no puede superar el subtotal.';
    END IF;

    INSERT INTO ventas (numero_factura, id_cliente, subtotal, descuento, total, estado)
    VALUES (p_numero_factura, p_id_cliente, v_subtotal, p_descuento, v_total, 'COMPLETADA')
    RETURNING id_venta INTO v_id_venta;

    INSERT INTO detalle_ventas (id_venta, id_producto, cantidad, precio_unitario, subtotal_linea)
    VALUES (v_id_venta, p_id_producto, p_cantidad, v_precio, v_subtotal);

    RAISE NOTICE 'Venta % registrada exitosamente con ID %.', p_numero_factura, v_id_venta;
END;
$$;


ALTER PROCEDURE public.sp_registrar_venta_simple(IN p_numero_factura character varying, IN p_id_cliente integer, IN p_id_producto integer, IN p_cantidad integer, IN p_descuento numeric) OWNER TO postgres;

--
-- Name: trg_fn_auditar_precio_producto(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_auditar_precio_producto() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.precio_venta <> OLD.precio_venta THEN
        INSERT INTO auditoria_movimientos (tabla_afectada, operacion, id_registro, detalle)
        VALUES (
            'productos',
            'UPDATE_PRECIO',
            NEW.id_producto,
            'Producto ' || NEW.codigo || ': precio_venta cambi¢ de ' || OLD.precio_venta || ' a ' || NEW.precio_venta
        );
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_auditar_precio_producto() OWNER TO postgres;

--
-- Name: trg_fn_auditar_ventas(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_auditar_ventas() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO auditoria_movimientos (tabla_afectada, operacion, id_registro, detalle)
        VALUES ('ventas', 'INSERT', NEW.id_venta, 'Nueva venta registrada: ' || NEW.numero_factura || ' por Bs. ' || NEW.total);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' AND NEW.estado = 'ANULADA' AND OLD.estado <> 'ANULADA' THEN
        INSERT INTO auditoria_movimientos (tabla_afectada, operacion, id_registro, detalle)
        VALUES ('ventas', 'ANULACION', NEW.id_venta, 'Venta anulada: ' || NEW.numero_factura);
        RETURN NEW;
    END IF;
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_auditar_ventas() OWNER TO postgres;

--
-- Name: trg_fn_descontar_stock(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_descontar_stock() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_stock_disponible INT;
BEGIN
    SELECT stock_actual INTO v_stock_disponible
    FROM productos
    WHERE id_producto = NEW.id_producto;

    IF v_stock_disponible < NEW.cantidad THEN
        RAISE EXCEPTION 'Stock insuficiente para el producto ID % (Disponible: %, Requerido: %)',
            NEW.id_producto, v_stock_disponible, NEW.cantidad;
    END IF;

    UPDATE productos
    SET stock_actual = stock_actual - NEW.cantidad
    WHERE id_producto = NEW.id_producto;

    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_descontar_stock() OWNER TO postgres;

--
-- Name: trg_fn_normalizar_producto(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_normalizar_producto() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    NEW.codigo := UPPER(TRIM(NEW.codigo));
    NEW.nombre := TRIM(NEW.nombre);
    RETURN NEW;
END;
$$;


ALTER FUNCTION public.trg_fn_normalizar_producto() OWNER TO postgres;

--
-- Name: trg_fn_proteger_venta_completada(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.trg_fn_proteger_venta_completada() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF OLD.estado = 'COMPLETADA' THEN
        RAISE EXCEPTION 'Operaci¢n denegada: No se permite eliminar una venta COMPLETADA (%). Debe anularla.', OLD.numero_factura;
    END IF;
    RETURN OLD;
END;
$$;


ALTER FUNCTION public.trg_fn_proteger_venta_completada() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: auditoria_movimientos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.auditoria_movimientos (
    id_auditoria integer NOT NULL,
    tabla_afectada character varying(50) NOT NULL,
    operacion character varying(15) NOT NULL,
    id_registro integer,
    detalle text NOT NULL,
    usuario_bd character varying(60) DEFAULT CURRENT_USER NOT NULL,
    fecha_evento timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL
);


ALTER TABLE public.auditoria_movimientos OWNER TO postgres;

--
-- Name: auditoria_movimientos_id_auditoria_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.auditoria_movimientos_id_auditoria_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.auditoria_movimientos_id_auditoria_seq OWNER TO postgres;

--
-- Name: auditoria_movimientos_id_auditoria_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.auditoria_movimientos_id_auditoria_seq OWNED BY public.auditoria_movimientos.id_auditoria;


--
-- Name: categorias; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.categorias (
    id_categoria integer NOT NULL,
    nombre character varying(80) NOT NULL,
    descripcion text,
    estado boolean DEFAULT true NOT NULL
);


ALTER TABLE public.categorias OWNER TO postgres;

--
-- Name: categorias_id_categoria_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.categorias_id_categoria_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.categorias_id_categoria_seq OWNER TO postgres;

--
-- Name: categorias_id_categoria_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.categorias_id_categoria_seq OWNED BY public.categorias.id_categoria;


--
-- Name: clientes; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.clientes (
    id_cliente integer NOT NULL,
    ci_nit character varying(20) NOT NULL,
    nombres character varying(80) NOT NULL,
    apellidos character varying(80) NOT NULL,
    telefono character varying(20),
    email character varying(100),
    fecha_registro date DEFAULT CURRENT_DATE NOT NULL
);


ALTER TABLE public.clientes OWNER TO postgres;

--
-- Name: clientes_id_cliente_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.clientes_id_cliente_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.clientes_id_cliente_seq OWNER TO postgres;

--
-- Name: clientes_id_cliente_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.clientes_id_cliente_seq OWNED BY public.clientes.id_cliente;


--
-- Name: detalle_ventas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.detalle_ventas (
    id_detalle integer NOT NULL,
    id_venta integer NOT NULL,
    id_producto integer NOT NULL,
    cantidad integer NOT NULL,
    precio_unitario numeric(10,2) NOT NULL,
    subtotal_linea numeric(12,2) NOT NULL,
    CONSTRAINT detalle_ventas_cantidad_check CHECK ((cantidad > 0)),
    CONSTRAINT detalle_ventas_precio_unitario_check CHECK ((precio_unitario > (0)::numeric)),
    CONSTRAINT detalle_ventas_subtotal_linea_check CHECK ((subtotal_linea >= (0)::numeric))
);


ALTER TABLE public.detalle_ventas OWNER TO postgres;

--
-- Name: detalle_ventas_id_detalle_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.detalle_ventas_id_detalle_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.detalle_ventas_id_detalle_seq OWNER TO postgres;

--
-- Name: detalle_ventas_id_detalle_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.detalle_ventas_id_detalle_seq OWNED BY public.detalle_ventas.id_detalle;


--
-- Name: productos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.productos (
    id_producto integer NOT NULL,
    codigo character varying(25) NOT NULL,
    nombre character varying(120) NOT NULL,
    id_categoria integer NOT NULL,
    id_proveedor integer NOT NULL,
    precio_compra numeric(10,2) NOT NULL,
    precio_venta numeric(10,2) NOT NULL,
    stock_actual integer DEFAULT 0 NOT NULL,
    stock_minimo integer DEFAULT 5 NOT NULL,
    estado character varying(15) DEFAULT 'ACTIVO'::character varying NOT NULL,
    CONSTRAINT productos_check CHECK ((precio_venta > precio_compra)),
    CONSTRAINT productos_estado_check CHECK (((estado)::text = ANY ((ARRAY['ACTIVO'::character varying, 'INACTIVO'::character varying])::text[]))),
    CONSTRAINT productos_precio_compra_check CHECK ((precio_compra > (0)::numeric)),
    CONSTRAINT productos_stock_actual_check CHECK ((stock_actual >= 0)),
    CONSTRAINT productos_stock_minimo_check CHECK ((stock_minimo >= 0))
);


ALTER TABLE public.productos OWNER TO postgres;

--
-- Name: productos_id_producto_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.productos_id_producto_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.productos_id_producto_seq OWNER TO postgres;

--
-- Name: productos_id_producto_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.productos_id_producto_seq OWNED BY public.productos.id_producto;


--
-- Name: proveedores; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.proveedores (
    id_proveedor integer NOT NULL,
    razon_social character varying(120) NOT NULL,
    nit character varying(20) NOT NULL,
    telefono character varying(20) NOT NULL,
    correo character varying(100),
    ciudad character varying(60) DEFAULT 'Potos¡'::character varying NOT NULL
);


ALTER TABLE public.proveedores OWNER TO postgres;

--
-- Name: proveedores_id_proveedor_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.proveedores_id_proveedor_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.proveedores_id_proveedor_seq OWNER TO postgres;

--
-- Name: proveedores_id_proveedor_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.proveedores_id_proveedor_seq OWNED BY public.proveedores.id_proveedor;


--
-- Name: ventas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ventas (
    id_venta integer NOT NULL,
    numero_factura character varying(20) NOT NULL,
    id_cliente integer NOT NULL,
    fecha_venta timestamp without time zone DEFAULT CURRENT_TIMESTAMP NOT NULL,
    subtotal numeric(12,2) DEFAULT 0 NOT NULL,
    descuento numeric(12,2) DEFAULT 0 NOT NULL,
    total numeric(12,2) DEFAULT 0 NOT NULL,
    estado character varying(15) DEFAULT 'COMPLETADA'::character varying NOT NULL,
    CONSTRAINT ventas_descuento_check CHECK ((descuento >= (0)::numeric)),
    CONSTRAINT ventas_estado_check CHECK (((estado)::text = ANY ((ARRAY['PENDIENTE'::character varying, 'COMPLETADA'::character varying, 'ANULADA'::character varying])::text[]))),
    CONSTRAINT ventas_subtotal_check CHECK ((subtotal >= (0)::numeric)),
    CONSTRAINT ventas_total_check CHECK ((total >= (0)::numeric))
);


ALTER TABLE public.ventas OWNER TO postgres;

--
-- Name: ventas_id_venta_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.ventas_id_venta_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.ventas_id_venta_seq OWNER TO postgres;

--
-- Name: ventas_id_venta_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.ventas_id_venta_seq OWNED BY public.ventas.id_venta;


--
-- Name: auditoria_movimientos id_auditoria; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.auditoria_movimientos ALTER COLUMN id_auditoria SET DEFAULT nextval('public.auditoria_movimientos_id_auditoria_seq'::regclass);


--
-- Name: categorias id_categoria; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.categorias ALTER COLUMN id_categoria SET DEFAULT nextval('public.categorias_id_categoria_seq'::regclass);


--
-- Name: clientes id_cliente; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.clientes ALTER COLUMN id_cliente SET DEFAULT nextval('public.clientes_id_cliente_seq'::regclass);


--
-- Name: detalle_ventas id_detalle; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.detalle_ventas ALTER COLUMN id_detalle SET DEFAULT nextval('public.detalle_ventas_id_detalle_seq'::regclass);


--
-- Name: productos id_producto; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.productos ALTER COLUMN id_producto SET DEFAULT nextval('public.productos_id_producto_seq'::regclass);


--
-- Name: proveedores id_proveedor; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.proveedores ALTER COLUMN id_proveedor SET DEFAULT nextval('public.proveedores_id_proveedor_seq'::regclass);


--
-- Name: ventas id_venta; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ventas ALTER COLUMN id_venta SET DEFAULT nextval('public.ventas_id_venta_seq'::regclass);


--
-- Data for Name: auditoria_movimientos; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.auditoria_movimientos (id_auditoria, tabla_afectada, operacion, id_registro, detalle, usuario_bd, fecha_evento) FROM stdin;
1	categorias	INSERT	1	Carga inicial de categor¡as del cat logo	postgres	2026-12-09 20:16:34.047195
2	proveedores	INSERT	1	Registro inicial de proveedores homologados	postgres	2026-12-09 20:16:34.047195
3	productos	INSERT	1	Ingreso inicial de inventario de smartphones	postgres	2026-12-09 20:16:34.047195
4	productos	INSERT	2	Ingreso inicial de inventario Xiaomi	postgres	2026-12-09 20:16:34.047195
5	clientes	INSERT	1	Alta inicial de cartera de clientes	postgres	2026-12-09 20:16:34.047195
6	ventas	INSERT	1	Registro hist¢rico de venta FAC-0001	postgres	2026-12-09 20:16:34.047195
7	ventas	INSERT	2	Registro hist¢rico de venta FAC-0002	postgres	2026-12-09 20:16:34.047195
8	ventas	INSERT	3	Registro hist¢rico de venta FAC-0003	postgres	2026-12-09 20:16:34.047195
9	ventas	INSERT	4	Registro hist¢rico de venta FAC-0004	postgres	2026-12-09 20:16:34.047195
10	ventas	INSERT	5	Registro hist¢rico de venta FAC-0005	postgres	2026-12-09 20:16:34.047195
11	ventas	INSERT	11	Nueva venta registrada: FAC-0011 por Bs. 230.00	postgres	2026-12-09 20:18:20.371007
12	productos	UPDATE_PRECIO	4	Producto PROD-004: precio_venta cambi¢ de 120.00 a 126.00	postgres	2026-12-09 20:18:20.409042
13	ventas	ANULACION	11	Venta anulada: FAC-0011	postgres	2026-12-09 20:18:20.414318
14	productos	UPDATE_PRECIO	4	Producto PROD-004: precio_venta cambi¢ de 126.00 a 132.30	postgres	2026-12-09 20:59:27.627644
\.


--
-- Data for Name: categorias; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.categorias (id_categoria, nombre, descripcion, estado) FROM stdin;
1	Smartphones	Tel‚fonos inteligentes de gama baja, media y alta	t
2	Accesorios M¢viles	Fundas, micas de vidrio templado y soportes	t
3	Cargadores y Cables	Adaptadores de carga r pida, cables USB-C y Lightning	t
4	Audio y Auriculares	Aud¡fonos inal mbricos, manos libres y parlantes	t
5	Wearables	Relojes inteligentes y bandas deportivas	t
6	Tablets	Tabletas digitales para estudio y trabajo	t
7	Almacenamiento	Memorias microSD, pendrives y discos port tiles	t
8	Repuestos T‚cnicos	Pantallas, bater¡as y conectores de carga	t
9	Redes y Conectividad	Routers, repetidores Wi-Fi y adaptadores	t
10	Perif‚ricos	Teclados Bluetooth, mouse inal mbricos y l pices ¢pticos	t
\.


--
-- Data for Name: clientes; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.clientes (id_cliente, ci_nit, nombres, apellidos, telefono, email, fecha_registro) FROM stdin;
1	5510201	Carlos Alberto	Mendoza Quispe	71823451	cmendoza@correo.bo	2026-12-09
2	6620302	Mar¡a Fernanda	Rojas Mamani	72434562	mrojas@correo.bo	2026-12-09
3	7730403	Jorge Luis	Vargas Condori	67945673	jvargas@correo.bo	2026-12-09
4	8840504	Ana Gabriela	Choque Flores	71856784	achoque@correo.bo	2026-12-09
5	9950605	Diego Armando	Paredes Nina	72467895	dparedes@correo.bo	2026-12-09
6	1060706	Luc¡a Beatriz	Salazar Ticona	68478906	lsalazar@correo.bo	2026-12-09
7	2070807	Fernando Jos‚	Guti‚rrez Cruz	71889017	fgutierrez@correo.bo	2026-12-09
8	3080908	Valeria Sof¡a	Castillo Huanca	72490128	vcastillo@correo.bo	2026-12-09
9	4091009	Andr‚s Mauricio	Ortega Apaza	67901239	aortega@correo.bo	2026-12-09
10	5101110	Paola Andrea	Navarro Torrez	71812340	pnavarro@correo.bo	2026-12-09
11	9988776	Roberto Carlos	Mamani Quispe	71899887	rmamani@correo.bo	2026-12-09
\.


--
-- Data for Name: detalle_ventas; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.detalle_ventas (id_detalle, id_venta, id_producto, cantidad, precio_unitario, subtotal_linea) FROM stdin;
1	1	1	1	2650.00	2650.00
2	2	2	1	2150.00	2150.00
3	3	3	1	45.00	45.00
4	3	4	1	120.00	120.00
5	4	5	2	195.00	390.00
6	5	6	1	360.00	360.00
7	6	7	1	1720.00	1720.00
8	7	8	2	95.00	190.00
9	8	9	2	160.00	320.00
10	9	10	1	275.00	275.00
11	11	4	2	120.00	240.00
\.


--
-- Data for Name: productos; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.productos (id_producto, codigo, nombre, id_categoria, id_proveedor, precio_compra, precio_venta, stock_actual, stock_minimo, estado) FROM stdin;
1	PROD-001	Smartphone Galaxy A55 128GB	1	1	2100.00	2650.00	25	5	ACTIVO
2	PROD-002	Smartphone Redmi Note 13 Pro	1	2	1650.00	2150.00	30	6	ACTIVO
3	PROD-003	Funda Antigolpes Transparente	2	5	18.00	45.00	80	15	ACTIVO
5	PROD-005	Auriculares Bluetooth TWS Pro	4	6	110.00	195.00	35	8	ACTIVO
6	PROD-006	Smartwatch Fit Band 8	5	3	240.00	360.00	20	5	ACTIVO
7	PROD-007	Tablet Pad SE 11 Pulgadas	6	1	1300.00	1720.00	15	4	ACTIVO
8	PROD-008	Memoria MicroSD 128GB Clase 10	7	10	55.00	95.00	60	12	ACTIVO
9	PROD-009	Bater¡a Original Reemplazo 5000mAh	8	7	90.00	160.00	18	5	ACTIVO
10	PROD-010	Router Dual Band AC1200	9	9	180.00	275.00	22	5	ACTIVO
4	PROD-004	Cargador R pido USB-C 33W	3	4	68.00	132.30	75	10	ACTIVO
\.


--
-- Data for Name: proveedores; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.proveedores (id_proveedor, razon_social, nit, telefono, correo, ciudad) FROM stdin;
1	Importadora Andina Tech S.R.L.	1020304011	26224510	ventas@andinatech.bo	La Paz
2	Distribuidora Bolivia M¢vil S.A.	2030405012	33445566	contacto@boliviamovil.bo	Santa Cruz
3	Global Celulares Potos¡ Ltda.	3040506013	26248899	info@globalcel.bo	Potos¡
4	TechSupply Cochabamba S.R.L.	4050607014	44556677	pedidos@techsupply.bo	Cochabamba
5	Accesorios del Sur E.I.R.L.	5060708015	26231122	sur.accesorios@mail.bo	Potos¡
6	MegaGadgets Importaciones S.A.	6070809016	22113344	comercial@megagadgets.bo	La Paz
7	ElectroParts Oruro S.R.L.	7080901017	25257788	soporte@electroparts.bo	Oruro
8	DigitalStore Tarija Ltda.	8090102018	46642233	ventas@digitaltarija.bo	Tarija
9	ConectaRed Bolivia S.A.	9010203019	33778899	redes@conectared.bo	Santa Cruz
10	InnovaComponentes S.R.L.	1122334410	26229900	compras@innovacomp.bo	Potos¡
\.


--
-- Data for Name: ventas; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ventas (id_venta, numero_factura, id_cliente, fecha_venta, subtotal, descuento, total, estado) FROM stdin;
1	FAC-0001	1	2026-11-20 10:15:00	2650.00	50.00	2600.00	COMPLETADA
2	FAC-0002	2	2026-11-21 11:30:00	2150.00	0.00	2150.00	COMPLETADA
3	FAC-0003	3	2026-11-22 15:45:00	165.00	0.00	165.00	COMPLETADA
4	FAC-0004	4	2026-11-23 16:20:00	390.00	10.00	380.00	COMPLETADA
5	FAC-0005	5	2026-11-24 09:50:00	360.00	0.00	360.00	COMPLETADA
6	FAC-0006	6	2026-11-25 14:10:00	1720.00	20.00	1700.00	COMPLETADA
7	FAC-0007	7	2026-11-26 17:05:00	190.00	0.00	190.00	COMPLETADA
8	FAC-0008	8	2026-11-27 12:40:00	320.00	0.00	320.00	COMPLETADA
9	FAC-0009	9	2026-11-28 18:15:00	275.00	0.00	275.00	COMPLETADA
10	FAC-0010	10	2026-11-29 10:00:00	240.00	0.00	240.00	COMPLETADA
11	FAC-0011	11	2026-12-09 20:18:20.371007	240.00	10.00	230.00	ANULADA
\.


--
-- Name: auditoria_movimientos_id_auditoria_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.auditoria_movimientos_id_auditoria_seq', 14, true);


--
-- Name: categorias_id_categoria_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.categorias_id_categoria_seq', 10, true);


--
-- Name: clientes_id_cliente_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.clientes_id_cliente_seq', 11, true);


--
-- Name: detalle_ventas_id_detalle_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.detalle_ventas_id_detalle_seq', 11, true);


--
-- Name: productos_id_producto_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.productos_id_producto_seq', 10, true);


--
-- Name: proveedores_id_proveedor_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.proveedores_id_proveedor_seq', 10, true);


--
-- Name: ventas_id_venta_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.ventas_id_venta_seq', 13, true);


--
-- Name: auditoria_movimientos auditoria_movimientos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.auditoria_movimientos
    ADD CONSTRAINT auditoria_movimientos_pkey PRIMARY KEY (id_auditoria);


--
-- Name: categorias categorias_nombre_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.categorias
    ADD CONSTRAINT categorias_nombre_key UNIQUE (nombre);


--
-- Name: categorias categorias_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.categorias
    ADD CONSTRAINT categorias_pkey PRIMARY KEY (id_categoria);


--
-- Name: clientes clientes_ci_nit_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.clientes
    ADD CONSTRAINT clientes_ci_nit_key UNIQUE (ci_nit);


--
-- Name: clientes clientes_email_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.clientes
    ADD CONSTRAINT clientes_email_key UNIQUE (email);


--
-- Name: clientes clientes_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.clientes
    ADD CONSTRAINT clientes_pkey PRIMARY KEY (id_cliente);


--
-- Name: detalle_ventas detalle_ventas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.detalle_ventas
    ADD CONSTRAINT detalle_ventas_pkey PRIMARY KEY (id_detalle);


--
-- Name: productos productos_codigo_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.productos
    ADD CONSTRAINT productos_codigo_key UNIQUE (codigo);


--
-- Name: productos productos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.productos
    ADD CONSTRAINT productos_pkey PRIMARY KEY (id_producto);


--
-- Name: proveedores proveedores_correo_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.proveedores
    ADD CONSTRAINT proveedores_correo_key UNIQUE (correo);


--
-- Name: proveedores proveedores_nit_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.proveedores
    ADD CONSTRAINT proveedores_nit_key UNIQUE (nit);


--
-- Name: proveedores proveedores_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.proveedores
    ADD CONSTRAINT proveedores_pkey PRIMARY KEY (id_proveedor);


--
-- Name: detalle_ventas uq_venta_producto; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.detalle_ventas
    ADD CONSTRAINT uq_venta_producto UNIQUE (id_venta, id_producto);


--
-- Name: ventas ventas_numero_factura_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ventas
    ADD CONSTRAINT ventas_numero_factura_key UNIQUE (numero_factura);


--
-- Name: ventas ventas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ventas
    ADD CONSTRAINT ventas_pkey PRIMARY KEY (id_venta);


--
-- Name: productos trg_auditar_cambio_precio; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_auditar_cambio_precio AFTER UPDATE ON public.productos FOR EACH ROW EXECUTE FUNCTION public.trg_fn_auditar_precio_producto();


--
-- Name: ventas trg_auditar_operaciones_venta; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_auditar_operaciones_venta AFTER INSERT OR UPDATE ON public.ventas FOR EACH ROW EXECUTE FUNCTION public.trg_fn_auditar_ventas();


--
-- Name: detalle_ventas trg_descontar_stock_venta; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_descontar_stock_venta AFTER INSERT ON public.detalle_ventas FOR EACH ROW EXECUTE FUNCTION public.trg_fn_descontar_stock();


--
-- Name: ventas trg_evitar_borrado_venta; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_evitar_borrado_venta BEFORE DELETE ON public.ventas FOR EACH ROW EXECUTE FUNCTION public.trg_fn_proteger_venta_completada();


--
-- Name: productos trg_normalizar_datos_producto; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_normalizar_datos_producto BEFORE INSERT OR UPDATE ON public.productos FOR EACH ROW EXECUTE FUNCTION public.trg_fn_normalizar_producto();


--
-- Name: detalle_ventas fk_detalle_producto; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.detalle_ventas
    ADD CONSTRAINT fk_detalle_producto FOREIGN KEY (id_producto) REFERENCES public.productos(id_producto) ON UPDATE CASCADE ON DELETE RESTRICT;


--
-- Name: detalle_ventas fk_detalle_venta; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.detalle_ventas
    ADD CONSTRAINT fk_detalle_venta FOREIGN KEY (id_venta) REFERENCES public.ventas(id_venta) ON UPDATE CASCADE ON DELETE CASCADE;


--
-- Name: productos fk_producto_categoria; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.productos
    ADD CONSTRAINT fk_producto_categoria FOREIGN KEY (id_categoria) REFERENCES public.categorias(id_categoria) ON UPDATE CASCADE ON DELETE RESTRICT;


--
-- Name: productos fk_producto_proveedor; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.productos
    ADD CONSTRAINT fk_producto_proveedor FOREIGN KEY (id_proveedor) REFERENCES public.proveedores(id_proveedor) ON UPDATE CASCADE ON DELETE RESTRICT;


--
-- Name: ventas fk_venta_cliente; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ventas
    ADD CONSTRAINT fk_venta_cliente FOREIGN KEY (id_cliente) REFERENCES public.clientes(id_cliente) ON UPDATE CASCADE ON DELETE RESTRICT;


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

GRANT USAGE ON SCHEMA public TO rol_admin;
GRANT USAGE ON SCHEMA public TO rol_vendedor;
GRANT USAGE ON SCHEMA public TO rol_almacenero;
GRANT USAGE ON SCHEMA public TO rol_auditor;
GRANT USAGE ON SCHEMA public TO rol_gerente;


--
-- Name: TABLE auditoria_movimientos; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT ON TABLE public.auditoria_movimientos TO rol_admin;
GRANT SELECT ON TABLE public.auditoria_movimientos TO rol_auditor;


--
-- Name: SEQUENCE auditoria_movimientos_id_auditoria_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.auditoria_movimientos_id_auditoria_seq TO rol_admin;


--
-- Name: TABLE categorias; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.categorias TO rol_admin;
GRANT SELECT ON TABLE public.categorias TO rol_vendedor;
GRANT SELECT,INSERT,UPDATE ON TABLE public.categorias TO rol_almacenero;
GRANT SELECT ON TABLE public.categorias TO rol_auditor;
GRANT SELECT ON TABLE public.categorias TO rol_gerente;


--
-- Name: SEQUENCE categorias_id_categoria_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.categorias_id_categoria_seq TO rol_admin;
GRANT SELECT,USAGE ON SEQUENCE public.categorias_id_categoria_seq TO rol_almacenero;


--
-- Name: TABLE clientes; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.clientes TO rol_admin;
GRANT SELECT,INSERT,UPDATE ON TABLE public.clientes TO rol_vendedor;
GRANT SELECT ON TABLE public.clientes TO rol_auditor;
GRANT SELECT ON TABLE public.clientes TO rol_gerente;


--
-- Name: SEQUENCE clientes_id_cliente_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.clientes_id_cliente_seq TO rol_admin;
GRANT SELECT,USAGE ON SEQUENCE public.clientes_id_cliente_seq TO rol_vendedor;


--
-- Name: TABLE detalle_ventas; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.detalle_ventas TO rol_admin;
GRANT SELECT,INSERT,UPDATE ON TABLE public.detalle_ventas TO rol_vendedor;
GRANT SELECT ON TABLE public.detalle_ventas TO rol_auditor;
GRANT SELECT ON TABLE public.detalle_ventas TO rol_gerente;


--
-- Name: SEQUENCE detalle_ventas_id_detalle_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.detalle_ventas_id_detalle_seq TO rol_admin;
GRANT SELECT,USAGE ON SEQUENCE public.detalle_ventas_id_detalle_seq TO rol_vendedor;


--
-- Name: TABLE productos; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.productos TO rol_admin;
GRANT SELECT ON TABLE public.productos TO rol_vendedor;
GRANT SELECT,INSERT,UPDATE ON TABLE public.productos TO rol_almacenero;
GRANT SELECT ON TABLE public.productos TO rol_auditor;
GRANT SELECT ON TABLE public.productos TO rol_gerente;


--
-- Name: COLUMN productos.precio_venta; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(precio_venta) ON TABLE public.productos TO rol_gerente;


--
-- Name: COLUMN productos.stock_minimo; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(stock_minimo) ON TABLE public.productos TO rol_gerente;


--
-- Name: COLUMN productos.estado; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(estado) ON TABLE public.productos TO rol_gerente;


--
-- Name: SEQUENCE productos_id_producto_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.productos_id_producto_seq TO rol_admin;
GRANT SELECT,USAGE ON SEQUENCE public.productos_id_producto_seq TO rol_almacenero;


--
-- Name: TABLE proveedores; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.proveedores TO rol_admin;
GRANT SELECT,INSERT,UPDATE ON TABLE public.proveedores TO rol_almacenero;
GRANT SELECT ON TABLE public.proveedores TO rol_auditor;
GRANT SELECT ON TABLE public.proveedores TO rol_gerente;


--
-- Name: SEQUENCE proveedores_id_proveedor_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.proveedores_id_proveedor_seq TO rol_admin;
GRANT SELECT,USAGE ON SEQUENCE public.proveedores_id_proveedor_seq TO rol_almacenero;


--
-- Name: TABLE ventas; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.ventas TO rol_admin;
GRANT SELECT,INSERT,UPDATE ON TABLE public.ventas TO rol_vendedor;
GRANT SELECT ON TABLE public.ventas TO rol_auditor;
GRANT SELECT ON TABLE public.ventas TO rol_gerente;


--
-- Name: SEQUENCE ventas_id_venta_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,USAGE ON SEQUENCE public.ventas_id_venta_seq TO rol_admin;
GRANT SELECT,USAGE ON SEQUENCE public.ventas_id_venta_seq TO rol_vendedor;


--
-- PostgreSQL database dump complete
--

\unrestrict NAMgNHFQ8AjacGgboar6050QnvVVX9gwI2Ou4paYjESJfMRoNX3oT5j8HPQJ5Fe

