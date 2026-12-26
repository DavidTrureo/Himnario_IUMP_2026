const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { getStorage } = require("firebase-admin/storage");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const admin = require("firebase-admin");
const path = require("path");
const fs = require("fs");
const os = require("os");
const crypto = require("crypto");

admin.initializeApp();

// Clave API de Gemini exclusiva para Himnario (configurada vía functions/.env o Secret Manager, separada de SIS-Control)
const SERVER_GEMINI_KEY = (process.env.GEMINI_API_KEY || "").trim();
const SERVER_GEMINI_KEYS_POOL = (process.env.GEMINI_API_KEYS || "")
  .split(",")
  .map((k) => k.trim())
  .filter((k) => k.length > 0);
const RETIRED_SHARED_KEY_SHA256 = "313169b173414d3361ce77463c2084bb66fc0c245e30a5349ab761442dfd45b7";

const GEMINI_MODELS = [
  "gemini-3.1-flash-lite",
  "gemini-3.5-flash-lite",
  "gemini-flash-latest",
  "gemini-flash-lite-latest",
  "gemini-3.6-flash",
];

const SEARCH_GEMINI_MODELS = [
  "gemini-3.1-flash-lite",
  "gemini-3.5-flash-lite",
  "gemini-flash-latest",
  "gemini-flash-lite-latest",
  "gemini-3.6-flash",
];

const COLLECTION_ORDER = ["iump", "especiales", "coros"];
const MAX_RESULTS_PER_COLLECTION = 10;

const SUPER_ADMIN_EMAILS = new Set([
  "admin@himnario.com",
  "david@himnario.com",
]);
const ADMIN_EMAILS = new Set([
  "admin@himnario.com",
  "david@himnario.com",
  "mariapaz@himnario.com",
  "revisores@himnario.com",
]);
const MAX_QUERY_LENGTH = 500;
const MAX_TITLE_LENGTH = 300;
const MAX_LYRICS_LENGTH = 25000;
const MAX_URL_LENGTH = 500;
const MAX_MIME_TYPE_LENGTH = 64;
const MAX_BASE64_IMAGE_LENGTH = 16 * 1024 * 1024;

let cachedDigestsMap = null;
let cachedEmbeddingsLoaded = false;
let cachedEmbeddingsMeta = null;
let cachedEmbeddingsBuffer = null;

function assertAdminRequest(request) {
  const email = request.auth && request.auth.token ? String(request.auth.token.email || "").toLowerCase() : "";
  if (!request.auth || !ADMIN_EMAILS.has(email)) {
    throw new HttpsError(
      "permission-denied",
      "Esta función requiere autenticación de administrador."
    );
  }
}

function assertSuperAdminRequest(request) {
  const email = request.auth && request.auth.token ? String(request.auth.token.email || "").toLowerCase() : "";
  if (!request.auth || !SUPER_ADMIN_EMAILS.has(email)) {
    throw new HttpsError(
      "permission-denied",
      "Esta operación de recuperación está reservada exclusivamente para el Super-Administrador."
    );
  }
}

function readValidatedText(value, maxLength, fieldName) {
  if (value === undefined || value === null) return "";
  if (typeof value !== "string") {
    throw new HttpsError(
      "invalid-argument",
      `El campo ${fieldName} debe ser texto.`
    );
  }
  const trimmed = value.trim();
  if (trimmed.length > maxLength) {
    throw new HttpsError(
      "invalid-argument",
      `El campo ${fieldName} excede el límite de ${maxLength} caracteres.`
    );
  }
  return trimmed;
}

function assertStringWithinLimit(value, maxLength, fieldName) {
  if (value !== undefined && value !== null && typeof value !== "string") {
    throw new HttpsError(
      "invalid-argument",
      `El campo ${fieldName} tiene un formato inválido.`
    );
  }
  if (typeof value === "string" && value.length > maxLength) {
    throw new HttpsError(
      "invalid-argument",
      `El campo ${fieldName} excede el tamaño máximo permitido.`
    );
  }
}

const MEMORY_RATE_BUCKETS = new Map();
const RATE_WINDOW_MS = 60 * 1000;

function resolveRateClientKey(request) {
  const email = request.auth && request.auth.token
    ? String(request.auth.token.email || "").toLowerCase()
    : "";
  if (email && ADMIN_EMAILS.has(email)) {
    return { key: `admin:${email}`, isAdmin: true, isVerified: true };
  }
  const hasAppCheck = Boolean(request.app && request.app.appId);
  const uid = request.auth && request.auth.uid ? String(request.auth.uid) : "";
  const rawReq = request.rawRequest || {};
  const xff = rawReq.headers ? String(rawReq.headers["x-forwarded-for"] || "") : "";
  const clientIp = (xff.split(",")[0] || rawReq.ip || "unknown").trim();
  const rawIdentity = uid ? `uid:${uid}` : `ip:${clientIp}`;
  const digest = crypto.createHash("sha256").update(rawIdentity).digest("hex").substring(0, 24);
  return {
    key: digest,
    isAdmin: false,
    isVerified: hasAppCheck || Boolean(uid),
  };
}

/**
 * Protección anti-flood de dos capas (memoria por instancia + ventana distribuida en Firestore)
 * para frenar scripts automatizados y abuso de cuota IA sin afectar a usuarios legítimos.
 */
async function enforceRateLimit(request, actionName, options = {}) {
  const {
    maxPerMinute = 15,
    unverifiedMaxPerMinute = 5,
    distributed = true,
  } = options;

  const client = resolveRateClientKey(request);
  const limit = client.isAdmin ? 60 : (client.isVerified ? maxPerMinute : unverifiedMaxPerMinute);
  const windowId = Math.floor(Date.now() / RATE_WINDOW_MS);
  const bucketId = `${actionName}:${client.key}:${windowId}`;

  // Capa 1: Control instantáneo en memoria (bloquea ráfagas en 0 ms)
  if (MEMORY_RATE_BUCKETS.size > 5000) {
    const oldestWindow = windowId - 2;
    for (const [k, v] of MEMORY_RATE_BUCKETS.entries()) {
      if (v.windowId < oldestWindow) MEMORY_RATE_BUCKETS.delete(k);
    }
  }
  const memEntry = MEMORY_RATE_BUCKETS.get(bucketId) || { count: 0, windowId };
  memEntry.count += 1;
  MEMORY_RATE_BUCKETS.set(bucketId, memEntry);

  if (memEntry.count > limit) {
    throw new HttpsError(
      "resource-exhausted",
      "Demasiadas solicitudes en poco tiempo. Espera unos segundos antes de volver a intentar."
    );
  }

  if (!distributed) return;

  // Capa 2: Ventana distribuida en Firestore (frena scripts que golpean múltiples instancias)
  try {
    const db = getFirestore();
    const ref = db.collection("rate_limits").doc(bucketId);
    const overLimit = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const current = snap.exists ? Number(snap.data().count || 0) : 0;
      if (current >= limit) return true;
      tx.set(ref, {
        count: current + 1,
        action: actionName,
        windowId,
        expiresAt: new Date((windowId + 5) * RATE_WINDOW_MS),
      }, { merge: true });
      return false;
    });
    if (overLimit) {
      throw new HttpsError(
        "resource-exhausted",
        "Límite temporal de solicitudes alcanzado. Intenta nuevamente en un minuto."
      );
    }
  } catch (err) {
    if (err instanceof HttpsError) throw err;
    console.warn(`[RateLimit] Advertencia en Firestore para ${actionName}:`, err.message);
  }
}

function isRetiredSharedKey(key) {
  if (!key) return false;
  const hash = crypto.createHash("sha256").update(key.trim()).digest("hex");
  return hash === RETIRED_SHARED_KEY_SHA256;
}

function getDigestsMap() {
  if (cachedDigestsMap !== null) return cachedDigestsMap;
  try {
    const filePath = path.join(__dirname, "data", "hymn_digests.json");
    if (fs.existsSync(filePath)) {
      cachedDigestsMap = JSON.parse(fs.readFileSync(filePath, "utf-8"));
    } else {
      cachedDigestsMap = {};
    }
  } catch (e) {
    console.warn("No se pudo cargar hymn_digests.json:", e.message);
    cachedDigestsMap = {};
  }
  return cachedDigestsMap;
}

function getServerEmbeddings() {
  if (cachedEmbeddingsLoaded) {
    return cachedEmbeddingsMeta && cachedEmbeddingsBuffer
      ? { meta: cachedEmbeddingsMeta, buffer: cachedEmbeddingsBuffer }
      : null;
  }
  cachedEmbeddingsLoaded = true;
  try {
    const metaPath = path.join(__dirname, "data", "hymn_embeddings_meta.json");
    const binPath = path.join(__dirname, "data", "hymn_embeddings.bin");
    if (fs.existsSync(metaPath) && fs.existsSync(binPath)) {
      cachedEmbeddingsMeta = JSON.parse(fs.readFileSync(metaPath, "utf-8"));
      cachedEmbeddingsBuffer = fs.readFileSync(binPath);
      return { meta: cachedEmbeddingsMeta, buffer: cachedEmbeddingsBuffer };
    }
  } catch (e) {
    console.warn("No se pudieron cargar embeddings en servidor:", e.message);
  }
  return null;
}

function resolveKeysToTry(userApiKey) {
  const keys = [];
  if (SERVER_GEMINI_KEY && !isRetiredSharedKey(SERVER_GEMINI_KEY)) {
    keys.push(SERVER_GEMINI_KEY);
  }
  for (const k of SERVER_GEMINI_KEYS_POOL) {
    if (!keys.includes(k) && !isRetiredSharedKey(k)) {
      keys.push(k);
    }
  }
  const cleanUserKey = (userApiKey || "").trim();
  if (
    cleanUserKey.length > 0 &&
    !keys.includes(cleanUserKey) &&
    !isRetiredSharedKey(cleanUserKey)
  ) {
    keys.push(cleanUserKey);
  }
  return keys;
}

/**
 * Obtiene el vector de consulta mediante gemini-embedding-001 (cuota separada ~1,000 RPD gratis)
 */
async function embedQueryText(query, keysToTry, dims = 256) {
  for (const currentKey of keysToTry) {
    try {
      const url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-embedding-001:embedContent";
      const res = await fetch(url, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": currentKey,
        },
        body: JSON.stringify({
          model: "models/gemini-embedding-001",
          content: { parts: [{ text: query }] },
          taskType: "RETRIEVAL_QUERY",
          outputDimensionality: dims,
        }),
      });
      if (res.ok) {
        const jsonRes = await res.json();
        const values = jsonRes && jsonRes.embedding && jsonRes.embedding.values;
        if (Array.isArray(values) && values.length === dims) {
          return values;
        }
      }
    } catch (e) {
      console.warn("embedQueryText falló:", e.message);
    }
  }
  return null;
}

function rankVectorCandidatesByCollection(queryVector, allowedCollections, topPerCollection = 18) {
  const emb = getServerEmbeddings();
  const digests = getDigestsMap();
  if (!emb || !queryVector) return {};

  const dims = emb.meta.dims || 256;
  const items = emb.meta.items || [];
  const buf = emb.buffer;
  if (queryVector.length !== dims || buf.length < items.length * dims) return {};

  let qNorm = 0;
  for (let d = 0; d < dims; d++) qNorm += queryVector[d] * queryVector[d];
  qNorm = Math.sqrt(qNorm) || 1;

  const buckets = {};
  for (const col of allowedCollections) buckets[col] = [];

  for (let i = 0; i < items.length; i++) {
    const item = items[i];
    const col = item.c;
    if (!buckets[col]) continue;
    const offset = i * dims;
    let dot = 0;
    let vNorm = 0;
    for (let d = 0; d < dims; d++) {
      const signed = buf.readInt8(offset + d) / 127.0;
      dot += signed * queryVector[d];
      vNorm += signed * signed;
    }
    const denom = Math.sqrt(vNorm) * qNorm;
    const sim = denom > 0 ? dot / denom : 0;
    buckets[col].push({ col, id: item.i, sim });
  }

  const out = {};
  for (const col of allowedCollections) {
    const list = buckets[col] || [];
    list.sort((a, b) => b.sim - a.sim);
    out[col] = list.slice(0, topPerCollection).map((entry) => {
      const d = digests[`${entry.col}-${entry.id}`];
      if (!d) return null;
      return {
        id: d.id,
        collection: d.collection,
        title: d.title,
        digest: d.digest,
      };
    }).filter(Boolean);
  }
  return out;
}

/**
 * Función genérica para invocar Gemini con fallback en cascada de modelos y claves
 */
async function callGeminiApi({
  prompt,
  inlineData = null,
  jsonOutput = true,
  temperature = 0.2,
  maxOutputTokens = 8192,
  models = GEMINI_MODELS,
  apiKey = null,
}) {
  const keysToTry = resolveKeysToTry(apiKey);
  if (keysToTry.length === 0) {
    const err = new Error("NO_API_KEY_CONFIGURED");
    err.code = "failed-precondition";
    throw err;
  }

  const parts = [{ text: prompt }];
  if (inlineData && inlineData.data) {
    parts.push({
      inlineData: {
        mimeType: inlineData.mimeType || "image/jpeg",
        data: inlineData.data,
      },
    });
  }

  const requestBody = JSON.stringify({
    contents: [{ parts }],
    generationConfig: {
      ...(jsonOutput ? { response_mime_type: "application/json" } : {}),
      temperature,
      maxOutputTokens,
    },
  });

  let lastError = null;
  let lastStatus = 0;
  for (const currentKey of keysToTry) {
    for (const model of models) {
      try {
        const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`;
        const res = await fetch(url, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": currentKey,
          },
          body: requestBody,
          signal: AbortSignal.timeout(18000),
        });

        if (res.ok) {
          const jsonRes = await res.json();
          const candidates = jsonRes.candidates;
          if (candidates && candidates.length > 0) {
            const resParts = candidates[0].content && candidates[0].content.parts;
            if (resParts && resParts.length > 0) {
              let text = resParts[0].text || "";
              if (jsonOutput) {
                text = text.replace(/```json/g, "").replace(/```/g, "").trim();
                return { data: JSON.parse(text), modelUsed: model, success: true };
              }
              return { text, modelUsed: model, success: true };
            }
          }
        } else {
          if (lastStatus !== 429) {
            lastStatus = res.status;
          }
          const errText = await res.text();
          console.warn(`Model ${model} with key ${currentKey.substring(0, 8)}... returned ${res.status}: ${errText}`);
          lastError = `Status ${res.status}: ${errText}`;
          if (res.status === 400 || res.status === 403 || res.status === 429) {
            break; // Clave inválida, sin permisos o cuota agotada (429): rotar inmediatamente a la siguiente clave del pool
          }
        }
      } catch (e) {
        console.warn(`Model ${model} exception: ${e.message}`);
        lastError = e.message;
      }
    }
  }

  const failure = new Error(`Gemini API failure: ${lastError}`);
  failure.httpStatus = lastStatus;
  throw failure;
}

function formatCollectionSectionTitle(col) {
  switch (col) {
    case "iump":
      return "Himnario Oficial IUMP";
    case "especiales":
      return "Alabanzas Especiales";
    case "coros":
      return "Coros de Avivamiento";
    default:
      return col.toUpperCase();
  }
}

function buildDefaultNoMoreReason(col, count) {
  const label = formatCollectionSectionTitle(col);
  if (count <= 0) {
    if (col === "iump") {
      return "Revisamos todo el Himnario IUMP y no encontramos himnos que aborden directamente este pasaje o concepto. Revisa las otras colecciones o intenta describir el tema con otras palabras.";
    }
    if (col === "especiales") {
      return "Ninguna alabanza especial de toda la base de datos desarrolla específicamente esta enseñanza o metáfora. Puedes explorar las otras secciones o ampliar la búsqueda con una palabra clave.";
    }
    if (col === "coros") {
      return "No hallamos coros en Coros de Avivamiento que se vinculen con claridad a esta búsqueda. Te sugerimos probar con un concepto espiritual más amplio (por ejemplo: «fe», «consuelo» o «victoria»).";
    }
    return `No se encontraron cantos relacionados en ${label}.`;
  }
  if (count < MAX_RESULTS_PER_COLLECTION) {
    if (col === "iump") {
      return `Estos son los ${count} himnos más acertados encontrados en todo el Himnario IUMP. No se encontraron más himnos con relación real para esta búsqueda.`;
    }
    if (col === "especiales") {
      return `Mostrando las ${count} alabanzas especiales más pertinentes de toda la base de datos. No se encontraron más especiales con vínculo espiritual directo para esta búsqueda.`;
    }
    if (col === "coros") {
      return `Estos son los ${count} coros más relacionados encontrados en Coros de Avivamiento. No hay más coros en esta colección que desarrollen directamente este tema.`;
    }
    return `No se encontraron más cantos relacionados en ${label}.`;
  }
  return `Mostrando los ${MAX_RESULTS_PER_COLLECTION} cantos más acertados de ${label}.`;
}

/**
 * Asistente Bíblico con IA y Búsqueda Semántica (v2 por colección 10+10+10 + compatibilidad v1)
 * Incluye caché en Firestore para responder en milisegundos sin consumir cuota.
 */
exports.searchHymnsWithAi = onCall({
  timeoutSeconds: 60,
  memory: "512MiB",
  maxInstances: 15,
}, async (request) => {
  await enforceRateLimit(request, "search_burst", {
    maxPerMinute: 30,
    unverifiedMaxPerMinute: 12,
    distributed: false,
  });

  const data = request.data || {};
  const query = readValidatedText(data.query, MAX_QUERY_LENGTH, "query");
  const rawMode = String(data.searchMode || "biblical").trim();
  const searchMode = rawMode === "conceptual" ? "conceptual" : "biblical";
  const schemaVersion = Number(data.schemaVersion || 1);
  assertStringWithinLimit(data.apiKey, 200, "apiKey");
  assertStringWithinLimit(data.catalogSignature, 100, "catalogSignature");
  const userApiKey = (data.apiKey || "").trim();

  if (!query) {
    throw new HttpsError("invalid-argument", "query is required");
  }

  const normQuery = query
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[^a-z0-9 ]/g, "")
    .trim();

  // ---------------- MODO V2: Hasta 10 cantos más acertados por colección ----------------
  if (schemaVersion >= 2) {
    const requestedColsRaw = Array.isArray(data.allowedCollections)
      ? data.allowedCollections.map((c) => String(c).toLowerCase().trim())
      : COLLECTION_ORDER;
    const allowedCollections = COLLECTION_ORDER.filter((c) =>
      requestedColsRaw.includes(c)
    );
    if (allowedCollections.length === 0) {
      throw new HttpsError("invalid-argument", "allowedCollections must not be empty");
    }

    const catalogSignature = String(data.catalogSignature || "base").trim();
    const cacheKey = crypto
      .createHash("sha256")
      .update(`${normQuery}_${searchMode}_${allowedCollections.join(",")}_${catalogSignature}_v2`)
      .digest("hex")
      .substring(0, 32);

    try {
      const db = getFirestore();
      const cachedSnap = await db.collection("ai_bible_cache_v2").doc(cacheKey).get();
      if (cachedSnap.exists) {
        const cached = cachedSnap.data();
        if (cached && cached.response) {
          console.log(`[Cache HIT v2] "${query}" (${allowedCollections.join(",")})`);
          return {
            ...cached.response,
            fromCache: true,
            schemaVersion: 2,
            success: true,
          };
        }
      }
    } catch (cacheErr) {
      console.warn("Error leyendo ai_bible_cache_v2:", cacheErr.message);
    }

    const keysToTry = resolveKeysToTry(userApiKey);
    if (keysToTry.length === 0) {
      throw new HttpsError("failed-precondition", "NO_API_KEY_CONFIGURED");
    }

    // Solo en cache-miss aplicamos cuota distribuida para proteger Gemini
    await enforceRateLimit(request, "search_ai", {
      maxPerMinute: 15,
      unverifiedMaxPerMinute: 6,
      distributed: true,
    });

    // 1. Mezclar candidatos vectoriales del servidor (si hay embeddings) + candidatos léxicos del cliente (incluye cantos nuevos Firestore/locales)
    const lexicalCandidates = data.lexicalCandidates || {};
    let vectorCandidates = {};
    if (getServerEmbeddings()) {
      const qVec = await embedQueryText(query, keysToTry, 256);
      if (qVec) {
        vectorCandidates = rankVectorCandidatesByCollection(
          qVec,
          allowedCollections,
          allowedCollections.length === 1 ? 26 : 18
        );
      }
    }

    const perColCap = allowedCollections.length === 1 ? 35 : 24;
    const candidateBlocks = [];
    const digestsMap = getDigestsMap();

    for (const col of allowedCollections) {
      const seen = new Set();
      const merged = [];

      const vecList = Array.isArray(vectorCandidates[col]) ? vectorCandidates[col] : [];
      const lexList = Array.isArray(lexicalCandidates[col]) ? lexicalCandidates[col] : [];

      for (const item of [...vecList, ...lexList]) {
        const idNum = Number(item && item.id);
        if (!idNum || seen.has(idNum)) continue;
        seen.add(idNum);
        const fallbackDigest = digestsMap[`${col}-${idNum}`]?.digest || "";
        const digest = String((item && item.digest) || fallbackDigest || "")
          .replace(/\s+/g, " ")
          .substring(0, 420);
        const title = String((item && item.title) || digestsMap[`${col}-${idNum}`]?.title || "").trim();
        if (!title) continue;
        merged.push(`${idNum}|${title}|${digest}`);
        if (merged.length >= perColCap) break;
      }

      candidateBlocks.push(
        `=== COLECCIÓN "${col}" (${formatCollectionSectionTitle(col)}) [ID|TÍTULO|LETRA_COMPACTA] ===\n${
          merged.length > 0 ? merged.join("\n") : "(Sin candidatos disponibles)"
        }`
      );
    }

    const modeGuidanceV2 = searchMode === "biblical"
      ? `MODO: ASISTENTE BÍBLICO Y HERMENÉUTICA DE PREDICACIÓN / SERMÓN
Misión: Actuar como teólogo bíblico, pastor e himnólogo evangélico pentecostal con profundo conocimiento de las Escrituras (RV1960) y del repertorio congregacional.

REGLAS ESTRICTAS DE ANÁLISIS Y PRECISIÓN:
1. LOCALIZACIÓN BÍBLICA: Identifica con precisión el pasaje o verdad doctrinal en "biblicalPassage" (ej: "Isaías 43:1-3", "Salmo 23:1-6", "1 Reyes 19:4-8"). Si es un tema general, anota 1 o 2 citas base representativas.
2. EXÉGESIS BREVE: En "biblicalContext" redacta 2 oraciones claras sobre el trasfondo espiritual y necesidad del alma. Define "spiritualTone" en 2-4 palabras.
3. EVALUACIÓN SEPARADA POR COLECCIÓN (HASTA 10 POR CADA UNA):
   - Debes evaluar POR SEPARADO cada colección solicitada (${allowedCollections.join(", ")}) leyendo su TÍTULO y su LETRA_COMPACTA real.
   - NO busques solo coincidencia literal de palabras: evalúa el mensaje teológico de estrofas y coros.
   - Para CADA colección solicitada, elige hasta los **10 cantos más acertados** (ordenados del #1 más certero al #10).
   - REGLA ANTI-RELLENO (OBLIGATORIA): NUNCA agregues cantos forzados, genéricos o de relleno solo para completar 10. Si en una colección solo hay 0, 3, 6 u 8 cantos con vínculo real con la predicación, devuelve ÚNICAMENTE esos y explica con amabilidad pastoral en "noMoreReason" (1-2 frases) que no se encontraron más coincidencias reales en esa colección.`
      : `MODO: BÚSQUEDA CONCEPTUAL, TEMÁTICA Y METAFÓRICA
Misión: Encontrar los cantos más acertados a partir de un tema, metáfora, historia bíblica o recuerdo de letra.

REGLAS ESTRICTAS DE PRECISIÓN:
1. Analiza la metáfora, enseñanza o recuerdo poético en "biblicalContext" (1-2 oraciones) y cita un pasaje afín opcional en "biblicalPassage" si aplica.
2. Evalúa POR SEPARADO cada colección solicitada (${allowedCollections.join(", ")}) leyendo su TÍTULO y su LETRA_COMPACTA real.
3. Para CADA colección solicitada, selecciona hasta los **10 cantos más acertados** (ordenados del #1 más certero al #10).
4. REGLA ANTI-RELLENO (OBLIGATORIA): Solo incluye cantos cuya letra o tema aborden genuinamente el concepto consultado. Si hay menos de 10 (o 0), devuelve solo los genuinos y explica brevemente en "noMoreReason" (1-2 frases amables) que no se encontraron más coincidencias reales en esa colección.`;

    const collectionsJsonShape = allowedCollections
      .map(
        (col) => `    "${col}": {
      "matches": [
        {
          "id": 123,
          "collection": "${col}",
          "title": "TÍTULO EXACTO DEL CANTO",
          "relevanceLevel": "alta",
          "relevanceReason": "1-2 frases concretas citando la idea, coro o estrofa que conecta con la búsqueda",
          "worshipMoment": "Sellar la Predicación | Llamado al Altar | Oración de Fe | Alabanza Congregacional"
        }
      ],
      "noMoreReason": "Explicación pastoral breve si se hallaron menos de 10 o 0 cantos en esta colección"
    }`
      )
      .join(",\n");

    const promptTextV2 = `${modeGuidanceV2}

CONSULTA DEL MINISTRO O CONGREGANTE:
"${query}"

CANDIDATOS PRESELECCIONADOS DE TODA LA BASE DE DATOS:
${candidateBlocks.join("\n\n")}

RESPONDE EXCLUSIVAMENTE CON UN OBJETO JSON VÁLIDO (sin \`\`\`json ni texto fuera del JSON):
{
  "summary": "Resumen en 1 frase del enfoque espiritual o tema hallado",
  "biblicalPassage": "Cita bíblica principal (ej: Isaías 43:1-3)",
  "biblicalContext": "Análisis exegético/espiritual breve y claro (2 oraciones)",
  "spiritualTone": "Consagración | Fe en la Prueba | Consuelo y Esperanza | Guerra Espiritual | Gracia y Perdón | Adoración",
  "keywords": ["tema1", "tema2", "tema3", "tema4"],
  "collections": {
${collectionsJsonShape}
  }
}`;

    try {
      const aiResult = await callGeminiApi({
        prompt: promptTextV2,
        jsonOutput: true,
        temperature: 0.15,
        maxOutputTokens: 8192,
        models: SEARCH_GEMINI_MODELS,
        apiKey: userApiKey,
      });

      const raw = aiResult.data || {};
      const rawCollections = (raw.collections && typeof raw.collections === "object")
        ? raw.collections
        : {};
      const normalizedCollections = {};
      const flatCompatResults = [];

      for (const col of allowedCollections) {
        const entry = rawCollections[col] || {};
        const rawList = Array.isArray(entry.matches) ? entry.matches : [];
        const cleanList = [];
        const seenIds = new Set();

        for (const m of rawList) {
          if (!m) continue;
          const idNum = Number(m.id);
          if (!idNum || seenIds.has(idNum)) continue;
          seenIds.add(idNum);
          const item = {
            id: idNum,
            collection: col,
            title: String(m.title || "").trim(),
            relevanceLevel: String(m.relevanceLevel || "alta").toLowerCase(),
            relevanceReason: String(m.relevanceReason || "Coincidencia conceptual con la búsqueda.").trim(),
            worshipMoment: String(m.worshipMoment || "Sellar la Predicación").trim(),
          };
          cleanList.push(item);
          flatCompatResults.push(item);
          if (cleanList.length >= MAX_RESULTS_PER_COLLECTION) break;
        }

        const aiReason = String(entry.noMoreReason || "").trim();
        const noMoreReason = cleanList.length >= MAX_RESULTS_PER_COLLECTION
          ? buildDefaultNoMoreReason(col, cleanList.length)
          : (aiReason.length >= 12 ? aiReason : buildDefaultNoMoreReason(col, cleanList.length));

        normalizedCollections[col] = {
          matches: cleanList,
          noMoreReason,
        };
      }

      const responsePayload = {
        schemaVersion: 2,
        summary: String(raw.summary || "Resultados identificados por el Asistente Bíblico").trim(),
        biblicalPassage: raw.biblicalPassage ? String(raw.biblicalPassage).trim() : null,
        biblicalContext: raw.biblicalContext ? String(raw.biblicalContext).trim() : null,
        spiritualTone: raw.spiritualTone ? String(raw.spiritualTone).trim() : null,
        keywords: Array.isArray(raw.keywords) ? raw.keywords.map((k) => String(k)) : [],
        collections: normalizedCollections,
        results: flatCompatResults,
      };

      try {
        const db = getFirestore();
        db.collection("ai_bible_cache_v2").doc(cacheKey).set({
          originalQuery: query,
          normalizedQuery: normQuery,
          searchMode,
          allowedCollections,
          catalogSignature,
          response: responsePayload,
          modelUsed: aiResult.modelUsed,
          updatedAt: FieldValue.serverTimestamp(),
        }).catch((e) => console.warn("Error guardando en ai_bible_cache_v2:", e.message));
      } catch (e) {
        console.warn("Error accediendo a Firestore para caché v2:", e.message);
      }

      return {
        ...responsePayload,
        fromCache: false,
        modelUsed: aiResult.modelUsed,
        success: true,
      };
    } catch (error) {
      console.error("Error en searchHymnsWithAi v2:", error);
      if (error.code === "failed-precondition") {
        throw new HttpsError("failed-precondition", error.message);
      }
      if (error.httpStatus === 429) {
        throw new HttpsError("resource-exhausted", error.message);
      }
      throw new HttpsError("internal", error.message);
    }
  }

  // ---------------- MODO V1 (Compatibilidad con versiones publicadas 1.0.32) ----------------
  const catalogIndex = (data.catalogIndex || "").trim();
  const cacheKeyV1 = crypto.createHash("sha256").update(`${normQuery}_${searchMode}`).digest("hex").substring(0, 32);

  try {
    const db = getFirestore();
    const cachedSnap = await db.collection("ai_bible_cache").doc(cacheKeyV1).get();
    if (cachedSnap.exists) {
      const cached = cachedSnap.data();
      if (cached && cached.response) {
        console.log(`[Cache HIT v1] Consulta respondida desde Firestore: "${query}"`);
        return {
          ...cached.response,
          fromCache: true,
          success: true,
        };
      }
    }
  } catch (cacheErr) {
    console.warn("Error leyendo ai_bible_cache:", cacheErr.message);
  }

  const modeGuidance = searchMode === "biblical"
    ? `MODO: ASISTENTE BÍBLICO Y HERMENÉUTICA DE PREDICACIÓN / SERMÓN
Misión: Actuar como un erudito teólogo bíblico, pastor e himnólogo cristiano con profundo conocimiento de las Sagradas Escrituras (Biblia Reina-Valera 1960) y de la himnología evangélica pentecostal (Himnario Oficial IUMP, Alabanzas Especiales y Coros Pentecostales).

REGLA DE ORO FUNDAMENTAL:
QUEDA ESTRICTAMENTE PROHIBIDO buscar por simple coincidencia superficial de palabras textuales aisladas.
Tu función como IA Bíblica Avanzada es comprender el fondo teológico y espiritual:

1. LOCALIZACIÓN E IDENTIFICACIÓN BÍBLICA:
   - Identifica con precisión qué pasaje sagrado es (Libro, Capítulo y Versículos) y regístralo en "biblicalPassage" (ej: "Isaías 43:1-3", "Salmo 23:1-6", "1 Reyes 19:4-8", "Efesios 6:10-18", "Lucas 15:11-32").

2. EXÉGESIS Y CONTEXTO ESPIRITUAL REAL:
   - En "biblicalContext", analiza en 2-3 oraciones el sentido espiritual profundo: el trasfondo histórico-doctrinal, qué necesidad del alma atiende y las promesas de Dios.
   - En "spiritualTone", define la atmósfera espiritual (ej: "Consagración", "Fe en la Prueba", "Guerra Espiritual", "Consuelo y Esperanza", "Gracia y Perdón", "Adoración y Alabanza").

3. HERMENÉUTICA CON EL CATÁLOGO DE CANTOS:
   - Selecciona entre 4 y 7 cantos del catálogo cuyo mensaje abrace esta palabra, AUNQUE EL CANTO NO CONTENGA LAS PALABRAS LITERALES.
   - "worshipMoment": Momento litúrgico idóneo ("Sellar la Predicación", "Llamado al Altar / Consagración", "Oración de Fe / Afligidos", "Alabanza Congregacional").
   - "relevanceReason": Explica con claridad pastoral por qué verdad teológica o estrofa se vincula con la enseñanza bíblica.`
    : `MODO: BÚSQUEDA CONCEPTUAL Y METAFÓRICA DE CANTOS
Misión: Ayudar a encontrar cantos a partir de un recuerdo difuso, metáfora, frase o historia:
1. Analiza el sentido poético y espiritual de la consulta.
2. Identifica los cantos del catálogo que abordan directa o metafóricamente estas ideas.
3. En "relevanceReason", detalla por qué coincide.
4. En "worshipMoment", sugiere el momento del culto adecuado.`;

  const promptText = `${modeGuidance}

CONSULTA DEL MINISTRO O CONGREGANTE:
"${query}"

CATÁLOGO OFICIAL DE CANTOS DISPONIBLES EN LA APP [ID|COLECCIÓN|TÍTULO]:
${catalogIndex}

RESPONDE EXCLUSIVAMENTE CON UN OBJETO JSON VÁLIDO (sin bloques de código markdown \`\`\`json, sin texto adicional):
{
  "summary": "Breve resumen del mensaje o concepto (1 frase)",
  "biblicalPassage": "Libro Capítulo:Versículos identificados (ej: Isaías 43:1-3, Salmo 23:1-6)",
  "biblicalContext": "Análisis exegético del pasaje bíblico o trasfondo doctrinal del sermón (2-3 oraciones claras)",
  "spiritualTone": "Consagración | Fe en la Prueba | Consuelo y Esperanza | Guerra Espiritual | Gracia y Perdón | Adoración",
  "results": [
    {
      "id": 123,
      "collection": "iump",
      "title": "TÍTULO DEL CANTO",
      "relevanceReason": "Conexión pastoral/doctrinal...",
      "worshipMoment": "Sellar la Predicación | Llamado al Altar | Oración de Fe | Congregacional"
    }
  ],
  "keywords": ["tema1", "tema2"]
}`;

  try {
    const aiResult = await callGeminiApi({
      prompt: promptText,
      jsonOutput: true,
      temperature: 0.2,
      models: SEARCH_GEMINI_MODELS,
      apiKey: userApiKey,
    });

    const responsePayload = aiResult.data;

    try {
      const db = getFirestore();
      db.collection("ai_bible_cache").doc(cacheKeyV1).set({
        originalQuery: query,
        normalizedQuery: normQuery,
        searchMode,
        response: responsePayload,
        modelUsed: aiResult.modelUsed,
        updatedAt: FieldValue.serverTimestamp(),
      }).catch((e) => console.warn("Error guardando en caché:", e.message));
    } catch (e) {
      console.warn("Error accediendo a Firestore para guardar:", e.message);
    }

    return {
      ...responsePayload,
      fromCache: false,
      modelUsed: aiResult.modelUsed,
      success: true,
    };
  } catch (error) {
    console.error("Error en searchHymnsWithAi:", error);
    if (error.httpStatus === 429) {
      throw new HttpsError("resource-exhausted", error.message);
    }
    throw new HttpsError("internal", error.message);
  }
});

/**
 * Escaneo OCR inteligente de fotografías de partituras/letras con IA
 */
exports.scanHymnWithAi = onCall({
  timeoutSeconds: 60,
  memory: "512MiB",
  maxInstances: 10,
}, async (request) => {
  await enforceRateLimit(request, "scan_ai", {
    maxPerMinute: 8,
    unverifiedMaxPerMinute: 3,
    distributed: true,
  });

  const data = request.data || {};
  const base64Image = data.base64Image;
  assertStringWithinLimit(base64Image, MAX_BASE64_IMAGE_LENGTH, "base64Image");
  assertStringWithinLimit(data.apiKey, 200, "apiKey");
  const mimeType = typeof data.mimeType === "string" &&
      data.mimeType.trim().length > 0 &&
      data.mimeType.trim().length <= MAX_MIME_TYPE_LENGTH
    ? data.mimeType.trim()
    : "image/jpeg";
  const userApiKey = (data.apiKey || "").trim();

  if (!base64Image) {
    throw new HttpsError("invalid-argument", "base64Image is required");
  }

  const promptText = `Eres un experto transcriptor de cantos e himnos cristianos. Analiza la imagen adjunta, que contiene la letra de un canto (puede tener acordes escritos arriba o entremedio).
Extrae la información y devuélvela ESTRICTAMENTE en formato JSON:
1. "title": Título de la canción (o "Título Desconocido").
2. "key": Tonalidad si está indicada (ej: "Sol Mayor", "La menor", "D", "Desconocida").
3. "timeSignature": Métrica si está indicada (ej: "4/4", "3/4", "Desconocida").
4. "lyrics": Extrae ÚNICAMENTE LA LETRA LIMPIA del canto. IGNORA COMPLETAMENTE TODOS LOS ACORDES que aparezcan arriba o entre las palabras (por ejemplo C, D, Em, LAm, DO, RE, SOL, etc.). Devuelve un texto limpio, ordenado prolijamente en estrofas y coros cantables.

JSON esperado:
{
  "title": "...",
  "key": "...",
  "timeSignature": "...",
  "lyrics": "..."
}`;

  try {
    const aiResult = await callGeminiApi({
      prompt: promptText,
      inlineData: { data: base64Image, mimeType },
      jsonOutput: true,
      temperature: 0.2,
      apiKey: userApiKey,
    });

    return {
      title: aiResult.data.title || "",
      key: aiResult.data.key || "",
      timeSignature: aiResult.data.timeSignature || "",
      lyrics: aiResult.data.lyrics || "",
      modelUsed: aiResult.modelUsed,
      success: true,
    };
  } catch (error) {
    console.error("Error en scanHymnWithAi:", error);
    throw new HttpsError("internal", error.message);
  }
});

/**
 * Búsqueda de letras de himnos en internet mediante IA
 */
exports.searchOnlineHymnWithAi = onCall({
  timeoutSeconds: 45,
  memory: "256MiB",
  maxInstances: 10,
}, async (request) => {
  await enforceRateLimit(request, "search_online_ai", {
    maxPerMinute: 10,
    unverifiedMaxPerMinute: 4,
    distributed: true,
  });

  const data = request.data || {};
  const query = readValidatedText(data.query, MAX_QUERY_LENGTH, "query");
  assertStringWithinLimit(data.apiKey, 200, "apiKey");
  const userApiKey = (data.apiKey || "").trim();

  if (!query) {
    throw new HttpsError("invalid-argument", "query is required");
  }

  const promptText = `Eres un himnólogo experto cristiano evangélico y pentecostal. Busca y provee la letra completa, auténtica y correcta del himno o coro cristiano solicitado: "${query}".
Devuelve ÚNICAMENTE un JSON con:
{
  "title": "TÍTULO EN MAYÚSCULAS",
  "lyrics": "Letra completa con sus estrofas y coro debidamente ordenados",
  "author": "Nombre del autor o 'Tradicional' si se desconoce"
}`;

  try {
    const aiResult = await callGeminiApi({
      prompt: promptText,
      jsonOutput: true,
      temperature: 0.2,
      apiKey: userApiKey,
    });

    return {
      title: aiResult.data.title || query,
      lyrics: aiResult.data.lyrics || "",
      author: aiResult.data.author || "",
      modelUsed: aiResult.modelUsed,
      success: true,
    };
  } catch (error) {
    console.error("Error en searchOnlineHymnWithAi:", error);
    throw new HttpsError("internal", error.message);
  }
});

/**
 * Corrector ortográfico y gramatical RAE con IA
 */
exports.correctGrammarWithAi = onCall({
  timeoutSeconds: 60,
  memory: "256MiB",
  maxInstances: 10,
}, async (request) => {
  await enforceRateLimit(request, "grammar_ai", {
    maxPerMinute: 15,
    unverifiedMaxPerMinute: 4,
    distributed: true,
  });

  const data = request.data || {};
  const title = readValidatedText(data.title, MAX_TITLE_LENGTH, "title");
  const lyrics = readValidatedText(data.lyrics, MAX_LYRICS_LENGTH, "lyrics");
  assertStringWithinLimit(data.apiKey, 200, "apiKey");
  const userApiKey = (data.apiKey || "").trim();

  if (!lyrics) {
    throw new HttpsError("invalid-argument", "lyrics is required");
  }

  const promptText = `Actúa como un corrector de estilo y editor lingüístico experto, aplicando estrictamente las normas ortográficas, gramaticales y de puntuación de la Real Academia Española (RAE). 

Tu tarea es revisar, corregir y formatear la letra de un canto cristiano respetando las siguientes reglas de manera obligatoria:

TÍTULO ORIGINAL:
${title}

LETRA ORIGINAL:
${lyrics}

REGLAS OBLIGATORIAS:
1. Mayúscula al inicio de cada línea:
   - Toda línea o verso DEBE iniciar siempre con letra mayúscula, sin importar el signo de puntuación de la línea anterior (estilo de versificación).
   - El resto de las palabras de la línea deben ir en minúsculas, salvo las excepciones indicadas en la regla 2.

2. Mayúsculas de respeto y nombres propios:
   - Nombres propios: Nombres de personas, ciudades, países, montes o regiones geográficas siempre inician con mayúscula (ej.: Jonás, Nínive, Jerusalén, Sinaí).
   - Nombres de la Deidad: Todas las personas de la Trinidad y sus nombres propios llevan mayúscula inicial (Dios, Jehová, Yahvé, Señor, Jesús, Cristo, Redentor, Salvador, Espíritu Santo, Consolador, Mesías, Emanuel). NOTA CONTEXTUAL: "Hijo" y "Padre" llevan mayúscula ÚNICAMENTE cuando aluden a Dios o a Cristo (ej.: "el Hijo de Dios", "el Padre"). Cuando se refieran a personas humanas o personajes de parábolas (ej.: "el hijo pródigo", "aquel hijo", "sus hijos", "un padre terrenal") DEBEN ir estrictamente en minúscula.
   - Minúsculas en pronombres personales y posesivos (Regla RAE y Criterio Reina-Valera 1960): Los pronombres personales («él», «tú», «ti», «te», «mí») y posesivos («su», «sus», «suyo», «tu», «tus», «tuyo») DEBEN escribirse SIEMPRE en MINÚSCULA en el cuerpo del verso, incluso cuando aludan directamente a Dios o a Cristo (ej.: «viviré con él», «confío en ti», «te alabo», «su amor», «sus moradas», «por tu gracia»). Solo llevan mayúscula si inician el verso o van tras punto o signo de cierre. No aplicar mayúscula reverencial a pronombres.
   - Minúsculas obligatorias en elementos de la naturaleza y astros (Regla RAE): Palabras como «tierra», «cielo», «sol», «luna», «mar», «mundo», «estrellas» van siempre en MINÚSCULA en textos poéticos, bíblicos y congregacionales (ej.: «toda la tierra tiembla», «el cielo y la tierra», «el sol brilló», «por toda la tierra»). La RAE reserva la mayúscula únicamente para tratados de astronomía científica cuando se refieren a planetas celestes.
   - Minúsculas en símbolos y conceptos doctrinales: Palabras como «cruz», «sangre», «gracia», «fe», «evangelio», «salvación», «vida», «muerte», «altar», «templo» van en MINÚSCULA (ej.: «ante la cruz del Salvador», «su sangre me limpió», «por gracia»).
   - Minúsculas en títulos y oficios humanos o generales: «ángel», «profeta», «apóstol», «pastor», «rey» (cuando aluda a reyes humanos o terrenales, ej.: «el rey David», «el profeta Isaías»). Únicamente lleva mayúscula cuando sea título directo de Cristo («Rey de reyes», «el Rey de gloria»).

3. Acentuación y tildes según contexto (RAE):
   - Analiza el contexto de cada verso para colocar las tildes diacríticas obligatorias (ej.: distinguir «él/el», «tú/tu», «mí/mi», «sí/si», «más/mas», «sé/se», «dé/de»).
   - Elimina tildes innecesarias o desaconsejadas por la RAE (ej.: «solo» y los pronombres demostrativos «este, ese, aquel» van siempre sin tilde; «fe», «dio», «vio», «fue», «fui» no llevan tilde por ser monosílabos).
   - Corrige tiempos verbales conjugados en pasado o futuro (ej.: olvidó, quemó, perdonó, destruyó, costó, cantaré). ESTO ES VITAL.

4. Signos de puntuación (PUNTUACIÓN LIGERA, POÉTICA Y CONTEXTUAL):
   - PRIMERO, lee el canto completo, analiza su contexto y entiende la fluidez de las ideas. Con esa información, gestiona cuidadosamente las puntuaciones (comas, puntos y comas, dos puntos, puntos seguidos).
   - Añade signos de puntuación respetando estrictamente el estilo poético y el sentido de la letra.
   - NO pongas punto final al terminar cada verso a menos que la idea u oración gramatical realmente termine ahí. Es vital dejar el verso sin puntuación al final si la idea continúa en el siguiente verso (encabalgamiento).
   - Usa los puntos (seguidos o finales) PRINCIPALMENTE para separar ideas completas o al terminar una estrofa o coro.
   - Usa comas, puntos y comas, o dos puntos para pausas lógicas breves que den verdadero sentido y fluidez a la lectura.
   - Aplica los signos de interrogación o exclamación (¡!, ¿?) donde correspondan para dar expresividad.
   - Corrige preposiciones incorrectas (ej: "inspirándose a Jehová" -> "inspirándose en Jehová").

5. Estructura y Etiquetas (¡INTOCABLES!):
   - DEBES conservar EXACTAMENTE TODAS las etiquetas estructurales como "CORO:", "FINAL:", "PUENTE:", "1.", "2.", etc.
   - NO las elimines, no las traduzcas, no las modifiques, ni las fusiones con el texto. Mantenlas en su propia línea, con sus saltos de línea originales.

6. Formato de salida (¡MUY IMPORTANTE!):
   - NO incluyas viñetas ni explicaciones.
   - Devuelve ÚNICAMENTE y ESTRICTAMENTE un objeto JSON válido con dos campos: "title" y "lyrics". No agregues bloques markdown ni texto adicional.

JSON esperado:
{
  "title": "El título corregido (mantenlo en mayúsculas)",
  "lyrics": "La letra corregida aplicando todas las reglas anteriores. Conserva los saltos de línea (\\n)."
}`;

  try {
    const aiResult = await callGeminiApi({
      prompt: promptText,
      jsonOutput: true,
      temperature: 0.3,
      apiKey: userApiKey,
    });

    return {
      title: aiResult.data.title || title,
      lyrics: aiResult.data.lyrics || lyrics,
      modelUsed: aiResult.modelUsed,
      success: true,
    };
  } catch (error) {
    console.error("Error en correctGrammarWithAi:", error);
    throw new HttpsError("internal", error.message);
  }
});

const UNREGISTERED_FCM_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
]);

/**
 * Verificación bajo demanda (dryRun) para detectar tokens FCM de apps desinstaladas.
 * No envía notificaciones reales ni ejecuta tareas programadas diarias.
 */
exports.checkInactiveDeviceUninstalls = onCall({
  timeoutSeconds: 60,
  memory: "256MiB",
  maxInstances: 3,
}, async (request) => {
  assertAdminRequest(request);

  const data = request.data || {};
  const rawMax = Number(data.maxToCheck);
  const maxToCheck = Number.isFinite(rawMax)
    ? Math.max(1, Math.min(500, Math.floor(rawMax)))
    : 500;

  const db = getFirestore();
  const installsRef = db.collection("device_installs");
  const messaging = getMessaging();

  const snapshot = await installsRef
    .where("installStatus", "==", "active")
    .where("hasFcmToken", "==", true)
    .orderBy("lastSeenAt", "asc")
    .limit(maxToCheck)
    .get();

  const candidates = [];
  for (const doc of snapshot.docs) {
    const token = doc.get("fcmToken");
    if (typeof token === "string" && token.trim().length > 10) {
      candidates.push({ ref: doc.ref, token: token.trim() });
    }
  }

  let activeVerified = 0;
  let newlyDetectedUninstalled = 0;
  let transientErrors = 0;

  if (candidates.length > 0) {
    const messages = candidates.map((item) => ({
      token: item.token,
      data: { ping: "dry_run_health_check" },
    }));

    const batchResponse = await messaging.sendEach(messages, true);
    const writeBatch = db.batch();
    let pendingWrites = 0;

    batchResponse.responses.forEach((resp, idx) => {
      const target = candidates[idx];
      if (resp.success) {
        activeVerified += 1;
        return;
      }

      const errCode = resp.error && resp.error.code ? String(resp.error.code) : "";
      if (UNREGISTERED_FCM_CODES.has(errCode)) {
        newlyDetectedUninstalled += 1;
        writeBatch.update(target.ref, {
          installStatus: "uninstalled_fcm",
          uninstalledDetectedAt: FieldValue.serverTimestamp(),
          lastTokenCheckAt: FieldValue.serverTimestamp(),
        });
        pendingWrites += 1;
      } else {
        transientErrors += 1;
      }
    });

    if (pendingWrites > 0) {
      await writeBatch.commit();
    }
  }

  const [totalSnap, activeSnap, uninstalledSnap] = await Promise.all([
    installsRef.count().get(),
    installsRef.where("installStatus", "==", "active").count().get(),
    installsRef.where("installStatus", "==", "uninstalled_fcm").count().get(),
  ]);

  return {
    success: true,
    checked: candidates.length,
    activeVerified,
    newlyDetectedUninstalled,
    transientErrors,
    totalRegistered: totalSnap.data().count || 0,
    totalActive: activeSnap.data().count || 0,
    totalUninstalledFcm: uninstalledSnap.data().count || 0,
  };
});

// ============================================================================
// RESPALDO AUTOMÁTICO DIARIO EN CLOUD STORAGE + RECUPERACIÓN ANTI-SABOTAJE
// ============================================================================
const BACKUP_BUCKET_NAME = "himnario-vito-2026.firebasestorage.app";
const BACKUP_PREFIX = "backups/catalog/";
const CATALOG_SNAPSHOT_PREFIX = "catalog_snapshots/";
const CATALOG_SYNC_COLLECTION = "app_config";
const CATALOG_SYNC_DOC = "catalog_sync";
const MAX_RECENT_CATALOG_OPS = 80;
const MAX_RETAINED_BACKUPS = 30;
const SAFE_BACKUP_FILE_RE = /^catalog_[0-9TZ_-]+\.json$/;

/**
 * Publica snapshots JSON públicos (comprimidos gzip) por colección en Cloud Storage
 * y actualiza el documento centinela `app_config/catalog_sync` (1 lectura por cliente).
 */
async function publishPublicCatalogSnapshots({ bucket, db, collectionsData, iso, revMs }) {
  const snapshotPaths = {};
  const counts = {};

  for (const colName of COLLECTION_ORDER) {
    const docsMap = collectionsData[colName] || {};
    const hymnsArray = Object.entries(docsMap).map(([docId, rawData]) => {
      const item = Object.assign({}, rawData);
      if (item.id === undefined || item.id === null) {
        const parsedId = Number(docId);
        if (!Number.isNaN(parsedId)) item.id = parsedId;
      }
      if (!item.collection) item.collection = colName;
      return item;
    });

    if (colName === "iump") {
      hymnsArray.sort((a, b) => Number(a.id || 0) - Number(b.id || 0));
    } else {
      hymnsArray.sort((a, b) =>
        String(a.title || "").localeCompare(String(b.title || ""), "es")
      );
    }

    const snapPath = `${CATALOG_SNAPSHOT_PREFIX}${colName}_latest.json`;
    const snapPayload = {
      schemaVersion: "1.0",
      collection: colName,
      revision: revMs,
      createdAt: iso,
      count: hymnsArray.length,
      hymns: hymnsArray,
    };

    const buf = Buffer.from(JSON.stringify(snapPayload), "utf8");
    await bucket.file(snapPath).save(buf, {
      gzip: true,
      resumable: false,
      metadata: {
        contentType: "application/json; charset=utf-8",
        cacheControl: "public, max-age=300",
        metadata: {
          collection: colName,
          revision: String(revMs),
          count: String(hymnsArray.length),
          createdAt: iso,
        },
      },
    });

    snapshotPaths[colName] = snapPath;
    counts[colName] = hymnsArray.length;
  }

  const syncRef = db.collection(CATALOG_SYNC_COLLECTION).doc(CATALOG_SYNC_DOC);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(syncRef);
    const existing = snap.exists ? snap.data() || {} : {};
    const existingCols = existing.collections || {};
    const existingOps = Array.isArray(existing.recentOps) ? existing.recentOps : [];

    const nextCols = {};
    let maxRevision = revMs;
    for (const colName of COLLECTION_ORDER) {
      const prevColRev = Number((existingCols[colName] && existingCols[colName].revision) || 0);
      const colRev = Math.max(prevColRev, revMs);
      if (colRev > maxRevision) maxRevision = colRev;
      nextCols[colName] = {
        revision: colRev,
        snapshotRevision: revMs,
        count: counts[colName] || 0,
      };
    }

    // Conservar solo operaciones estrictamente posteriores a este snapshot
    const survivingOps = existingOps
      .filter((op) => Number(op && op.rev) > revMs)
      .slice(-MAX_RECENT_CATALOG_OPS);

    tx.set(
      syncRef,
      {
        schemaVersion: "1.0",
        revision: Math.max(Number(existing.revision || 0), maxRevision),
        snapshotRevision: revMs,
        updatedAt: iso,
        snapshotPaths,
        collections: nextCols,
        recentOps: survivingOps,
      },
      { merge: true }
    );
  });

  return { snapshotRevision: revMs, snapshotPaths, counts };
}

/**
 * Registra uno o más cambios puntuales de catálogo en `app_config/catalog_sync`
 * para propagación en tiempo real con 1 sola lectura por cliente.
 */
async function recordServerCatalogChanges(db, ops) {
  if (!Array.isArray(ops) || ops.length === 0) return;
  const syncRef = db.collection(CATALOG_SYNC_COLLECTION).doc(CATALOG_SYNC_DOC);
  const nowIso = new Date().toISOString();

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(syncRef);
    const existing = snap.exists ? snap.data() || {} : {};
    const existingCols = Object.assign({}, existing.collections || {});
    const existingOps = Array.isArray(existing.recentOps) ? [...existing.recentOps] : [];

    let nextRev = Math.max(Date.now(), Number(existing.revision || 0) + 1);
    for (const op of ops) {
      const colName = String(op.col || "").trim();
      const hymnId = Number(op.id);
      const kind = op.op === "delete" ? "delete" : "upsert";
      if (!COLLECTION_ORDER.includes(colName) || Number.isNaN(hymnId)) continue;

      const rev = nextRev;
      nextRev += 1;
      existingOps.push({ rev, col: colName, id: hymnId, op: kind });
      const prevCol = existingCols[colName] || {};
      existingCols[colName] = {
        revision: rev,
        snapshotRevision: Number(prevCol.snapshotRevision || existing.snapshotRevision || 0),
        count: Number(prevCol.count || 0),
      };
    }

    const finalRev = nextRev - 1;
    tx.set(
      syncRef,
      {
        schemaVersion: "1.0",
        revision: finalRev,
        updatedAt: nowIso,
        collections: existingCols,
        recentOps: existingOps.slice(-MAX_RECENT_CATALOG_OPS),
      },
      { merge: true }
    );
  });
}

function serializeFirestoreValue(val) {
  if (val === null || val === undefined) return val;
  if (typeof val.toDate === "function") {
    return val.toDate().toISOString();
  }
  if (Array.isArray(val)) {
    return val.map(serializeFirestoreValue);
  }
  if (typeof val === "object") {
    const out = {};
    for (const [k, v] of Object.entries(val)) {
      out[k] = serializeFirestoreValue(v);
    }
    return out;
  }
  return val;
}

async function performCatalogCloudBackup({ trigger = "scheduled", triggeredBy = "sistema" }) {
  const db = getFirestore();
  const bucket = getStorage().bucket(BACKUP_BUCKET_NAME);

  const collectionsData = {};
  let totalHymns = 0;

  for (const colName of COLLECTION_ORDER) {
    const snap = await db.collection(colName).get();
    const docs = {};
    snap.forEach((doc) => {
      docs[doc.id] = serializeFirestoreValue(doc.data());
      totalHymns += 1;
    });
    collectionsData[colName] = docs;
  }

  const now = new Date();
  const iso = now.toISOString();
  const stamp = iso.replace(/[:.]/g, "-").slice(0, 19);
  const fileName = `catalog_${stamp}.json`;
  const fullPath = `${BACKUP_PREFIX}${fileName}`;

  const payload = {
    schemaVersion: "1.0",
    createdAt: iso,
    trigger,
    triggeredBy,
    totalHymns,
    counts: {
      iump: Object.keys(collectionsData.iump || {}).length,
      especiales: Object.keys(collectionsData.especiales || {}).length,
      coros: Object.keys(collectionsData.coros || {}).length,
    },
    collections: collectionsData,
  };

  const jsonBuffer = Buffer.from(JSON.stringify(payload), "utf8");
  const metadata = {
    contentType: "application/json; charset=utf-8",
    metadata: {
      totalHymns: String(totalHymns),
      trigger,
      triggeredBy,
      createdAt: iso,
    },
  };

  await bucket.file(fullPath).save(jsonBuffer, metadata);
  await bucket.file(`${BACKUP_PREFIX}latest.json`).save(jsonBuffer, metadata);

  // Publicar también los 3 snapshots JSON públicos comprimidos + actualizar `app_config/catalog_sync`
  const revMs = now.getTime();
  const snapshotMeta = await publishPublicCatalogSnapshots({
    bucket,
    db,
    collectionsData,
    iso,
    revMs,
  });

  // Mantener retención circular de los últimos 30 respaldos fechados
  const [files] = await bucket.getFiles({ prefix: BACKUP_PREFIX });
  const datedFiles = files
    .filter((f) => SAFE_BACKUP_FILE_RE.test(path.basename(f.name)))
    .sort((a, b) => b.name.localeCompare(a.name));

  if (datedFiles.length > MAX_RETAINED_BACKUPS) {
    const toDelete = datedFiles.slice(MAX_RETAINED_BACKUPS);
    await Promise.all(toDelete.map((f) => f.delete().catch(() => null)));
  }

  return {
    fileName,
    createdAt: iso,
    totalHymns,
    sizeBytes: jsonBuffer.length,
    counts: payload.counts,
    snapshotRevision: snapshotMeta.snapshotRevision,
  };
}

/**
 * Respaldo automático diario (03:00 AM hora Chile) en Google Cloud Storage
 * fuera de Firestore, protegido contra borrados desde la aplicación.
 */
exports.scheduledCatalogBackup = onSchedule(
  {
    schedule: "0 3 * * *",
    timeZone: "America/Santiago",
    memory: "256MiB",
    timeoutSeconds: 120,
    maxInstances: 1,
  },
  async () => {
    const result = await performCatalogCloudBackup({
      trigger: "scheduled_daily",
      triggeredBy: "Cloud Scheduler (03:00 AM)",
    });
    console.log(">>> [Backup Diario OK]", JSON.stringify(result));
  }
);

/**
 * Permite al administrador generar un respaldo inmediato en Cloud Storage.
 */
exports.runManualCatalogBackup = onCall(
  {
    timeoutSeconds: 120,
    memory: "256MiB",
    maxInstances: 2,
  },
  async (request) => {
    assertAdminRequest(request);
    const actorEmail = String(request.auth.token.email || "admin@himnario.com");
    const result = await performCatalogCloudBackup({
      trigger: "manual",
      triggeredBy: actorEmail,
    });
    return { success: true, ...result };
  }
);

/**
 * Lista los respaldos disponibles alojados en Cloud Storage (solo Admin).
 */
exports.listCatalogBackups = onCall(
  {
    timeoutSeconds: 30,
    memory: "256MiB",
    maxInstances: 3,
  },
  async (request) => {
    assertAdminRequest(request);
    const bucket = getStorage().bucket(BACKUP_BUCKET_NAME);
    const [files] = await bucket.getFiles({ prefix: BACKUP_PREFIX });

    const backups = files
      .filter((f) => SAFE_BACKUP_FILE_RE.test(path.basename(f.name)))
      .map((f) => {
        const meta = f.metadata || {};
        const custom = meta.metadata || {};
        return {
          fileName: path.basename(f.name),
          createdAt: custom.createdAt || meta.timeCreated || "",
          sizeBytes: Number(meta.size || 0),
          totalHymns: Number(custom.totalHymns || 0),
          trigger: custom.trigger || "scheduled",
          triggeredBy: custom.triggeredBy || "sistema",
        };
      })
      .sort((a, b) => b.fileName.localeCompare(a.fileName));

    return { success: true, backups };
  }
);

/**
 * Compara un respaldo alojado en Cloud Storage contra Firestore actual y devuelve
 * los cantos que existían en el respaldo pero fueron borrados en producción.
 */
exports.inspectCloudBackupMissingHymns = onCall(
  {
    timeoutSeconds: 60,
    memory: "256MiB",
    maxInstances: 2,
  },
  async (request) => {
    assertSuperAdminRequest(request);
    const fileName = String((request.data && request.data.fileName) || "").trim();
    if (!SAFE_BACKUP_FILE_RE.test(fileName)) {
      throw new HttpsError("invalid-argument", "Nombre de respaldo no válido.");
    }

    const bucket = getStorage().bucket(BACKUP_BUCKET_NAME);
    const file = bucket.file(`${BACKUP_PREFIX}${fileName}`);
    const [exists] = await file.exists();
    if (!exists) {
      throw new HttpsError("not-found", "El respaldo solicitado no existe.");
    }

    const [content] = await file.download();
    const backup = JSON.parse(content.toString("utf8"));
    const db = getFirestore();

    const missing = [];
    for (const colName of COLLECTION_ORDER) {
      const backupDocs = (backup.collections && backup.collections[colName]) || {};
      const liveSnap = await db.collection(colName).select().get();
      const liveIds = new Set(liveSnap.docs.map((d) => d.id));

      for (const [docId, docData] of Object.entries(backupDocs)) {
        if (!liveIds.has(docId)) {
          missing.push({
            collection: colName,
            docId,
            id: Number(docData.id || docId) || 0,
            title: String(docData.title || "Sin título"),
            tone: String(docData.tone || ""),
            hasAudio: Boolean(docData.audioUrl && String(docData.audioUrl).trim().length > 0),
            sheetMusicCount: Array.isArray(docData.sheetMusicUrls) ? docData.sheetMusicUrls.length : 0,
          });
        }
      }
    }

    return {
      success: true,
      fileName,
      backupCreatedAt: backup.createdAt || "",
      missingCount: missing.length,
      missing,
    };
  }
);

/**
 * Restaura uno o todos los cantos faltantes desde un respaldo inmutable de Cloud Storage
 * de vuelta a Firestore y deja trazabilidad oficial en `audit_logs` (solo Super-Admin).
 */
exports.restoreHymnsFromCloudBackup = onCall(
  {
    timeoutSeconds: 120,
    memory: "256MiB",
    maxInstances: 2,
  },
  async (request) => {
    assertSuperAdminRequest(request);
    const data = request.data || {};
    const fileName = String(data.fileName || "").trim();
    const restoreAllMissing = Boolean(data.restoreAllMissing);
    const targetCollection = String(data.collection || "").trim();
    const targetDocId = String(data.docId || "").trim();

    if (!SAFE_BACKUP_FILE_RE.test(fileName)) {
      throw new HttpsError("invalid-argument", "Nombre de respaldo no válido.");
    }

    const bucket = getStorage().bucket(BACKUP_BUCKET_NAME);
    const file = bucket.file(`${BACKUP_PREFIX}${fileName}`);
    const [exists] = await file.exists();
    if (!exists) {
      throw new HttpsError("not-found", "El respaldo solicitado no existe.");
    }

    const [content] = await file.download();
    const backup = JSON.parse(content.toString("utf8"));
    const db = getFirestore();
    const actorEmail = String(request.auth.token.email || "david@himnario.com");
    const actorName = actorEmail === "david@himnario.com" ? "David" : "Admin";

    let restoredCount = 0;

    if (restoreAllMissing) {
      for (const colName of COLLECTION_ORDER) {
        const backupDocs = (backup.collections && backup.collections[colName]) || {};
        const liveSnap = await db.collection(colName).select().get();
        const liveIds = new Set(liveSnap.docs.map((d) => d.id));

        for (const [docId, docData] of Object.entries(backupDocs)) {
          if (!liveIds.has(docId)) {
            await db.collection(colName).doc(docId).set(docData);
            await db.collection("audit_logs").add({
              action: "restore",
              collection: colName,
              hymnId: Number(docData.id || docId) || 0,
              hymnTitle: String(docData.title || "Sin título").slice(0, 300),
              actorName,
              actorEmail,
              summary: `Restaurado desde respaldo en la nube (${fileName})`,
              timestamp: FieldValue.serverTimestamp(),
              previousSnapshot: null,
            });
            restoredCount += 1;
          }
        }
      }
      if (restoredCount > 0) {
        await performCatalogCloudBackup({
          trigger: "post_restore",
          triggeredBy: actorEmail,
        });
      }
    } else {
      if (!COLLECTION_ORDER.includes(targetCollection) || !targetDocId) {
        throw new HttpsError("invalid-argument", "Colección o ID de canto inválido.");
      }
      const backupDocs = (backup.collections && backup.collections[targetCollection]) || {};
      const docData = backupDocs[targetDocId];
      if (!docData) {
        throw new HttpsError("not-found", "El canto no existe dentro de ese respaldo.");
      }
      await db.collection(targetCollection).doc(targetDocId).set(docData);
      await recordServerCatalogChanges(db, [
        { col: targetCollection, id: Number(docData.id || targetDocId) || 0, op: "upsert" },
      ]);
      await db.collection("audit_logs").add({
        action: "restore",
        collection: targetCollection,
        hymnId: Number(docData.id || targetDocId) || 0,
        hymnTitle: String(docData.title || "Sin título").slice(0, 300),
        actorName,
        actorEmail,
        summary: `Restaurado desde respaldo en la nube (${fileName})`,
        timestamp: FieldValue.serverTimestamp(),
        previousSnapshot: null,
      });
      restoredCount = 1;
    }

    return { success: true, restoredCount, fileName };
  }
);

// =============================================================================
// AUTOLIMPIEZA PROGRAMADA DE DATOS TEMPORALES Y BASURA (0% RIESGO PARA CANTOS)
// =============================================================================
const TEMP_STORAGE_PREFIXES = ["temp/", "tmp/", "uploads_temp/"];

async function deleteDocRefsInBatches(db, docRefs) {
  let deleted = 0;
  for (let i = 0; i < docRefs.length; i += 400) {
    const batch = db.batch();
    const slice = docRefs.slice(i, i + 400);
    for (const ref of slice) {
      batch.delete(ref);
    }
    await batch.commit();
    deleted += slice.length;
  }
  return deleted;
}

/**
 * Elimina únicamente registros efímeros vencidos en Firestore y archivos en prefijos
 * temporales de Storage. NUNCA toca cantos, partituras (`sheet_music/`),
 * audios oficiales (`audios/`), respaldos (`backups/`) ni bitácora (`audit_logs`).
 */
async function performDatabaseCleanup({ trigger = "scheduled", triggeredBy = "sistema" } = {}) {
  const db = getFirestore();
  const bucket = getStorage().bucket(BACKUP_BUCKET_NAME);
  const nowMs = Date.now();

  const stats = {
    rateLimitsDeleted: 0,
    tvRoomsDeleted: 0,
    liveSessionsDeleted: 0,
    liveWorshipRoomsDeleted: 0,
    tempStorageFilesDeleted: 0,
    trigger,
    triggeredBy,
    executedAt: new Date(nowMs).toISOString(),
  };

  // 1. Ventanas expiradas de rate_limits
  const expiredRateSnap = await db
    .collection("rate_limits")
    .where("expiresAt", "<=", new Date(nowMs))
    .limit(400)
    .get();
  if (!expiredRateSnap.empty) {
    stats.rateLimitsDeleted = await deleteDocRefsInBatches(
      db,
      expiredRateSnap.docs.map((d) => d.ref)
    );
  }

  // 2. Salas efímeras de Smart TV (tv_rooms) con más de 48 horas
  const tvCutoffMs = nowMs - 48 * 60 * 60 * 1000;
  const tvSnap = await db.collection("tv_rooms").get();
  const tvToDelete = [];
  for (const doc of tvSnap.docs) {
    const d = doc.data() || {};
    const ts = Number(d.clientTimestamp || d.createdAt || 0);
    if (ts > 0 && ts < tvCutoffMs) {
      tvToDelete.push(doc.ref);
    }
  }
  if (tvToDelete.length > 0) {
    stats.tvRoomsDeleted = await deleteDocRefsInBatches(db, tvToDelete);
  }

  // 3. Sesiones antiguas de Modo Director QR (live_sessions > 14 días, o finalizadas > 7 días)
  const sessionCutoffDate = new Date(nowMs - 14 * 24 * 60 * 60 * 1000);
  const endedCutoffDate = new Date(nowMs - 7 * 24 * 60 * 60 * 1000);
  const sessionsSnap = await db.collection("live_sessions").get();
  for (const doc of sessionsSnap.docs) {
    const d = doc.data() || {};
    const createdAt = d.createdAt && typeof d.createdAt.toDate === "function"
      ? d.createdAt.toDate()
      : null;
    const isEnded = d.status === "ended";
    const shouldDelete =
      (createdAt && createdAt < sessionCutoffDate) ||
      (isEnded && createdAt && createdAt < endedCutoffDate);

    if (shouldDelete) {
      const partSnap = await doc.ref.collection("participants").get();
      if (!partSnap.empty) {
        await deleteDocRefsInBatches(
          db,
          partSnap.docs.map((p) => p.ref)
        );
      }
      await doc.ref.delete();
      stats.liveSessionsDeleted += 1;
    }
  }

  // 4. Salas antiguas de live_worship_rooms (> 14 días)
  const worshipSnap = await db.collection("live_worship_rooms").get();
  const worshipToDelete = [];
  for (const doc of worshipSnap.docs) {
    const d = doc.data() || {};
    const updatedAt = d.updatedAt && typeof d.updatedAt.toDate === "function"
      ? d.updatedAt.toDate()
      : null;
    if (updatedAt && updatedAt < sessionCutoffDate) {
      worshipToDelete.push(doc.ref);
    }
  }
  if (worshipToDelete.length > 0) {
    stats.liveWorshipRoomsDeleted = await deleteDocRefsInBatches(db, worshipToDelete);
  }

  // 5. Archivos temporales en Storage (SOLO prefijos temporales explícitos > 7 días)
  // NUNCA toca `sheet_music/`, `audios/`, `backups/` ni `catalog_snapshots/`.
  const tempCutoffMs = nowMs - 7 * 24 * 60 * 60 * 1000;
  for (const prefix of TEMP_STORAGE_PREFIXES) {
    const [files] = await bucket.getFiles({ prefix });
    for (const file of files) {
      const timeCreated = file.metadata && file.metadata.timeCreated
        ? Date.parse(file.metadata.timeCreated)
        : 0;
      if (timeCreated > 0 && timeCreated < tempCutoffMs) {
        await file.delete().catch(() => {});
        stats.tempStorageFilesDeleted += 1;
      }
    }
  }

  console.log(">>> [Autolimpieza OK]", JSON.stringify(stats));
  return stats;
}

/**
 * Autolimpieza automática semanal: todos los domingos a las 04:00 AM (America/Santiago).
 */
exports.scheduledDatabaseCleanup = onSchedule(
  {
    schedule: "0 4 * * 0",
    timeZone: "America/Santiago",
    timeoutSeconds: 180,
    memory: "256MiB",
    maxInstances: 1,
  },
  async () => {
    await performDatabaseCleanup({
      trigger: "scheduled",
      triggeredBy: "cloud_scheduler",
    });
  }
);

/**
 * Ejecuta una autolimpieza segura bajo demanda (solo Administradores).
 */
exports.runManualDatabaseCleanup = onCall(
  {
    timeoutSeconds: 120,
    memory: "256MiB",
    maxInstances: 2,
  },
  async (request) => {
    assertAdminRequest(request);
    const actorEmail = String(request.auth.token.email || "admin@himnario.com");
    const stats = await performDatabaseCleanup({
      trigger: "manual",
      triggeredBy: actorEmail,
    });
    return { success: true, ...stats };
  }
);
