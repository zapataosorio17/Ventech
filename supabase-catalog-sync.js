import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const supabase = createClient("https://yatuqlksqovgkczzumzo.supabase.co", "sb_publishable__KIj1REr4hQXJeoAlYu1lA_1tLL6yDn");
const provisioningAuth = createClient(
  "https://yatuqlksqovgkczzumzo.supabase.co",
  "sb_publishable__KIj1REr4hQXJeoAlYu1lA_1tLL6yDn",
  { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } },
);
const readLocalProducts = () => {
  const current = JSON.parse(localStorage.getItem("vt_products") || "[]");
  if (current.length) return current;
  return JSON.parse(localStorage.getItem("vt_products_backup") || "[]");
};
const cleanColors = (value) => Array.isArray(value) ? value : String(value || "").split(",").map((x) => x.trim()).filter(Boolean);

async function currentStaff() {
  const { data: userData } = await supabase.auth.getUser();
  if (!userData.user) throw new Error("Inicia sesión con una cuenta administradora.");
  const { data: profile, error } = await supabase.from("profiles").select("role,active").eq("id", userData.user.id).single();
  if (error || !profile?.active || !["administrador", "supervisor", "empleado"].includes(profile.role)) throw new Error("Tu cuenta no tiene permisos para sincronizar el catálogo.");
  return profile;
}

async function syncProducts(products = readLocalProducts()) {
  const unique = new Map();
  products.forEach((product) => {
    const name = String(product.name || "").trim().toLowerCase();
    // La lista remota se ordena de más reciente a más antigua. Ante datos
    // duplicados conservamos la primera versión, que contiene la última edición.
    if (name && !unique.has(name)) unique.set(name, product);
  });
  products = Array.from(unique.values());
  localStorage.setItem("vt_products", JSON.stringify(products));
  await currentStaff();
  if (!products.length) {
    const { error } = await supabase.from("products").delete().gte("id", 0);
    if (error) throw error;
    return 0;
  }
  const { data: categories, error: categoryError } = await supabase.from("categories").select("id,name");
  if (categoryError) throw categoryError;
  const categoryMap = new Map((categories || []).map((item) => [item.name.toLowerCase(), item.id]));
  for (const product of products) {
    const categoryName = String(product.category || "Sin categoría").trim();
    let categoryId = categoryMap.get(categoryName.toLowerCase());
    if (!categoryId) {
      const { data, error } = await supabase.from("categories").insert({ name: categoryName, active: true }).select("id,name").single();
      if (error) throw error;
      categoryId = data.id;
      categoryMap.set(data.name.toLowerCase(), data.id);
    }
    const colorVariants = Array.isArray(product.colorVariants) ? product.colorVariants : [];
    const images = colorVariants[0]?.images?.length ? colorVariants[0].images : Array.isArray(product.images) && product.images.length ? product.images : product.image ? [product.image] : [];
    const payload = {
      legacy_id: Number(product.id), category_id: categoryId, name: product.name || "Producto sin nombre",
      description: product.description || "", specifications: product.specs || "", price: Number(product.price) || 0,
      discount_percent: Number(product.discount) || 0, vat_percent: Number(product.vat) || 19,
      stock_minimum: 5,
      status: product.enabled === false ? "inhabilitado" : "activo", capacity: product.capacity || null,
      available_colors: cleanColors(product.colors), color_variants: colorVariants, images, featured: Boolean(product.featured || Number(product.discount) > 0),
    };
    const { error } = await supabase.from("products").upsert(payload, { onConflict: "legacy_id" });
    if (error) throw error;
  }
  const localIds = products.map((product) => Number(product.id)).filter(Number.isFinite);
  const { data: remoteProducts, error: remoteError } = await supabase.from("products").select("legacy_id");
  if (remoteError) throw remoteError;
  const staleIds = (remoteProducts || []).map((product) => Number(product.legacy_id)).filter((id) => Number.isFinite(id) && !localIds.includes(id));
  if (staleIds.length) {
    const { error: deleteError } = await supabase.from("products").delete().in("legacy_id", staleIds);
    if (deleteError) throw deleteError;
  }
  const backup = JSON.stringify(products);
  if (backup.length < 1000000) {
    try { localStorage.setItem("vt_products_backup", backup); } catch (_) {}
  }
  return products.length;
}

async function listCategories(includeInactive = false) {
  await currentStaff();
  let query = supabase.from("categories").select("id,name,active").order("name");
  if (!includeInactive) query = query.eq("active", true);
  const { data, error } = await query;
  if (error) throw error;
  return data || [];
}

async function createCategory(name) {
  await currentStaff();
  name = String(name || "").trim();
  if (!name) throw new Error("Escribe el nombre de la categoría.");
  const { data, error } = await supabase
    .from("categories")
    .insert({ name, active: true })
    .select("id,name,active")
    .single();
  if (error) {
    if (error.code === "23505") throw new Error("La categoría ya existe.");
    throw error;
  }
  return data;
}

async function renameCategory(id, name) {
  await currentStaff();
  name = String(name || "").trim();
  if (!name) throw new Error("El nombre de la categoría no puede estar vacío.");
  const { data, error } = await supabase
    .from("categories")
    .update({ name })
    .eq("id", Number(id))
    .select("id,name,active")
    .single();
  if (error) {
    if (error.code === "23505") throw new Error("La categoría ya existe.");
    throw error;
  }
  return data;
}

async function deleteCategory(id) {
  await currentStaff();
  const { error } = await supabase.rpc("delete_category", { p_category_id: id });
  if (error) throw error;
}

async function listProfiles() {
  await currentStaff();
  const { data, error } = await supabase.rpc("admin_list_profiles");
  if (error) {
    if (error.code === "PGRST202") {
      throw new Error("Falta instalar Database/16_supabase_listar_usuarios.sql en Supabase.");
    }
    throw error;
  }
  return Array.isArray(data) ? data : [];
}

async function setProfileActive(id, active) {
  await currentStaff();
  const { error } = await supabase.rpc("admin_set_profile_active", {
    p_user_id: id,
    p_active: Boolean(active),
  });
  if (error) {
    if (error.code === "PGRST202") throw new Error("Falta instalar Database/19_supabase_reparar_administracion_usuarios.sql en Supabase.");
    throw error;
  }
}

async function deleteProfile(id) {
  await currentStaff();
  const { error } = await supabase.rpc("admin_delete_user", { p_user_id: id });
  if (error) {
    if (error.code === "PGRST202") throw new Error("Falta instalar Database/19_supabase_reparar_administracion_usuarios.sql en Supabase.");
    throw error;
  }
}

async function changeUserPassword(id, password) {
  await currentStaff();
  const { error } = await supabase.rpc("admin_change_user_password", {
    p_user_id: id,
    p_new_password: password,
  });
  if (error) {
    if (error.code === "PGRST202") throw new Error("Falta instalar Database/19_supabase_reparar_administracion_usuarios.sql en Supabase.");
    throw error;
  }
}

async function createManagedUser({ fullName, email, password, role, permissions }) {
  const staff = await currentStaff();
  if (staff?.role !== "administrador") throw new Error("Solo un administrador puede crear usuarios.");
  const normalizedRole = String(role || "cliente").trim().toLowerCase();
  const { data, error } = await provisioningAuth.auth.signUp({
    email: String(email || "").trim(),
    password,
    options: { data: { full_name: String(fullName || "").trim() } },
  });
  if (error) throw error;
  if (!data.user) throw new Error("Supabase no devolvió la cuenta creada.");
  const { error: configureError } = await supabase.rpc("admin_configure_new_user", {
    p_user_id: data.user.id,
    p_role: normalizedRole,
    p_permissions: Array.isArray(permissions) ? permissions : [],
  });
  if (configureError) {
    if (configureError.code === "PGRST202") throw new Error("Falta instalar Database/20_supabase_crear_usuarios.sql en Supabase.");
    throw configureError;
  }
  return data.user;
}

async function listOrders() {
  await currentStaff();
  const { data, error } = await supabase.rpc("admin_list_orders");
  if (error) {
    if (error.code === "PGRST202") throw new Error("Falta instalar Database/21_supabase_administrar_pedidos.sql en Supabase.");
    throw error;
  }
  return Array.isArray(data) ? data : [];
}

async function updateOrderStatus(id, status) {
  await currentStaff();
  const normalized = String(status || "").trim().toLowerCase().replace(/ /g, "_");
  const { data, error } = await supabase.rpc("admin_update_order_status", {
    p_order_id: Number(id),
    p_status: normalized,
  });
  if (error) {
    if (error.code === "PGRST202") throw new Error("Falta instalar Database/21_supabase_administrar_pedidos.sql en Supabase.");
    throw error;
  }
  return data;
}

async function signOut() {
  await supabase.auth.signOut();
  localStorage.removeItem("vt_user");
  sessionStorage.removeItem("vt_staff");
}

window.VentechSupabaseCatalog = {
  syncProducts,
  listCategories,
  createCategory,
  renameCategory,
  deleteCategory,
  listProfiles,
  setProfileActive,
  deleteProfile,
  changeUserPassword,
  createManagedUser,
  listOrders,
  updateOrderStatus,
  signOut,
};
