library(duckdb)
library(DBI)

#' Get DuckDB connection
#' @param path Path to database file
#' @return DuckDB connection object
get_db_connection <- function(path = "data/notebooks.duckdb") {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)

  con <- dbConnect(duckdb(), dbdir = path)

  # Create base tables first (idempotent), then run migrations to add columns/indexes

  init_schema(con)
  run_pending_migrations(con)

  con
}

#' Close DuckDB connection safely
#' @param con DuckDB connection
close_db_connection <- function(con) {
  tryCatch(
    {
      DBI::dbDisconnect(con, shutdown = TRUE)
    },
    error = function(e) {
      message("Note: ", e$message)
    }
  )
}

#' Initialize database schema
#' @param con DuckDB connection
init_schema <- function(con) {
  # Notebooks table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS notebooks (
      id VARCHAR PRIMARY KEY,
      name VARCHAR NOT NULL,
      type VARCHAR NOT NULL,
      search_query VARCHAR,
      search_filters VARCHAR,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  "
  )

  # Documents table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS documents (
      id VARCHAR PRIMARY KEY,
      notebook_id VARCHAR NOT NULL,
      filename VARCHAR NOT NULL,
      filepath VARCHAR NOT NULL,
      full_text VARCHAR,
      page_count INTEGER,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (notebook_id) REFERENCES notebooks(id)
    )
  "
  )

  # Abstracts table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS abstracts (
      id VARCHAR PRIMARY KEY,
      notebook_id VARCHAR NOT NULL,
      paper_id VARCHAR NOT NULL,
      title VARCHAR NOT NULL,
      authors VARCHAR,
      abstract VARCHAR,
      keywords VARCHAR,
      year INTEGER,
      venue VARCHAR,
      pdf_url VARCHAR,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (notebook_id) REFERENCES notebooks(id)
    )
  "
  )

  # Chunks table (embedding stored as comma-separated string for portability)
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS chunks (
      id VARCHAR PRIMARY KEY,
      source_id VARCHAR NOT NULL,
      source_type VARCHAR NOT NULL,
      chunk_index INTEGER NOT NULL,
      content VARCHAR NOT NULL,
      embedding VARCHAR,
      page_number INTEGER,
      page_range VARCHAR
    )
  "
  )

  # Settings table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS settings (
      key VARCHAR PRIMARY KEY,
      value VARCHAR
    )
  "
  )

  # Migrations: Add columns to existing tables if missing
  # Migration: Add keywords column to abstracts table (added 2026-02-05)
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN keywords VARCHAR")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )

  # Migration: Add excluded_paper_ids column to notebooks table (added 2026-02-06)
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE notebooks ADD COLUMN excluded_paper_ids VARCHAR DEFAULT '[]'")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )

  # Migration: Add work_type columns to abstracts table (added 2026-02-06)
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN work_type VARCHAR")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN work_type_crossref VARCHAR")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )

  # Migration: Add OA status and citation columns to abstracts table (added 2026-02-06, Phase 2)
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN oa_status VARCHAR")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN is_oa BOOLEAN DEFAULT FALSE")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN cited_by_count INTEGER DEFAULT 0")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN referenced_works_count INTEGER DEFAULT 0")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE abstracts ADD COLUMN fwci DOUBLE")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )

  # Quality filter cache tables (added 2026-02-06)
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS predatory_publishers (
      id INTEGER PRIMARY KEY,
      name VARCHAR NOT NULL,
      name_normalized VARCHAR NOT NULL,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  "
  )

  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS predatory_journals (
      id INTEGER PRIMARY KEY,
      name VARCHAR NOT NULL,
      name_normalized VARCHAR NOT NULL,
      is_hijacked BOOLEAN DEFAULT FALSE,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  "
  )

  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS retracted_papers (
      doi VARCHAR PRIMARY KEY,
      title VARCHAR,
      retraction_date VARCHAR,
      reason VARCHAR,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  "
  )

  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS quality_cache_meta (
      source VARCHAR PRIMARY KEY,
      last_updated TIMESTAMP,
      record_count INTEGER
    )
  "
  )

  # Cost tracking table
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS cost_log (
      id VARCHAR PRIMARY KEY,
      session_id VARCHAR NOT NULL,
      operation VARCHAR NOT NULL,
      model VARCHAR NOT NULL,
      prompt_tokens INTEGER DEFAULT 0,
      completion_tokens INTEGER DEFAULT 0,
      total_tokens INTEGER DEFAULT 0,
      estimated_cost DOUBLE DEFAULT 0.0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    )
  "
  )

  # Import runs table (Phase 35: Bulk DOI Import, Phase 36: BibTeX Import)
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS import_runs (
      id VARCHAR PRIMARY KEY,
      notebook_id VARCHAR NOT NULL,
      name VARCHAR NOT NULL,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      total_count INTEGER NOT NULL DEFAULT 0,
      imported_count INTEGER NOT NULL DEFAULT 0,
      failed_count INTEGER NOT NULL DEFAULT 0,
      skipped_count INTEGER NOT NULL DEFAULT 0,
      source VARCHAR DEFAULT 'doi_bulk',
      FOREIGN KEY (notebook_id) REFERENCES notebooks(id)
    )
  "
  )

  # Import run items table (Phase 35: per-DOI results)
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS import_run_items (
      id VARCHAR PRIMARY KEY,
      run_id VARCHAR NOT NULL,
      doi VARCHAR NOT NULL,
      status VARCHAR NOT NULL,
      error_reason VARCHAR,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (run_id) REFERENCES import_runs(id)
    )
  "
  )

  # Citation audit tables (Phase 37: Citation Audit)
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS citation_audit_runs (
      id VARCHAR PRIMARY KEY,
      notebook_id VARCHAR NOT NULL,
      status VARCHAR DEFAULT 'running',
      total_papers INTEGER DEFAULT 0,
      backward_count INTEGER DEFAULT 0,
      forward_count INTEGER DEFAULT 0,
      missing_found INTEGER DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      completed_at TIMESTAMP,
      FOREIGN KEY (notebook_id) REFERENCES notebooks(id)
    )
  "
  )

  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS citation_audit_results (
      id VARCHAR PRIMARY KEY,
      run_id VARCHAR NOT NULL,
      notebook_id VARCHAR NOT NULL,
      work_id VARCHAR NOT NULL,
      title VARCHAR,
      authors VARCHAR,
      year INTEGER,
      doi VARCHAR,
      cited_by_count INTEGER DEFAULT 0,
      backward_count INTEGER DEFAULT 0,
      forward_count INTEGER DEFAULT 0,
      collection_frequency INTEGER DEFAULT 0,
      imported BOOLEAN DEFAULT FALSE,
      FOREIGN KEY (run_id) REFERENCES citation_audit_runs(id)
    )
  "
  )

  # Document figures table (Stage 2: PDF Image Pipeline, Epic #44)
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS document_figures (
      id VARCHAR PRIMARY KEY,
      document_id VARCHAR NOT NULL,
      notebook_id VARCHAR NOT NULL,
      page_number INTEGER NOT NULL,
      file_path VARCHAR NOT NULL,
      extracted_caption VARCHAR,
      llm_description VARCHAR,
      figure_label VARCHAR,
      width INTEGER,
      height INTEGER,
      file_size INTEGER,
      image_type VARCHAR,
      extraction_method VARCHAR,
      quality_score REAL,
      presentation_hint VARCHAR,
      is_excluded BOOLEAN DEFAULT FALSE,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (document_id) REFERENCES documents(id),
      FOREIGN KEY (notebook_id) REFERENCES notebooks(id)
    )
  "
  )

  # Research refiner tables
  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS refiner_runs (
      id VARCHAR PRIMARY KEY,
      anchor_type VARCHAR NOT NULL,
      anchor_intent VARCHAR,
      anchor_seed_ids VARCHAR,
      source_type VARCHAR NOT NULL,
      source_notebook_id VARCHAR,
      mode VARCHAR DEFAULT 'discovery',
      weights VARCHAR,
      status VARCHAR DEFAULT 'running',
      total_candidates INTEGER DEFAULT 0,
      scored_count INTEGER DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      completed_at TIMESTAMP
    )
  "
  )

  dbExecute(
    con,
    "
    CREATE TABLE IF NOT EXISTS refiner_results (
      id VARCHAR PRIMARY KEY,
      run_id VARCHAR NOT NULL,
      paper_id VARCHAR NOT NULL,
      title VARCHAR,
      authors VARCHAR,
      abstract VARCHAR,
      year INTEGER,
      venue VARCHAR,
      doi VARCHAR,
      work_type VARCHAR,
      work_type_crossref VARCHAR,
      cited_by_count INTEGER DEFAULT 0,
      fwci DOUBLE,
      seed_connectivity DOUBLE DEFAULT 0,
      bridge_score DOUBLE DEFAULT 0,
      citation_velocity DOUBLE DEFAULT 0,
      ubiquity_penalty DOUBLE DEFAULT 0,
      utility_score DOUBLE DEFAULT 0,
      embedding_similarity DOUBLE,
      llm_utility_score DOUBLE,
      llm_rationale VARCHAR,
      user_action VARCHAR DEFAULT 'pending',
      FOREIGN KEY (run_id) REFERENCES refiner_runs(id)
    )
  "
  )

  dbExecute(
    con,
    "
    CREATE INDEX IF NOT EXISTS idx_refiner_results_run_id ON refiner_results(run_id)
  "
  )

  # Migration: Add work_type columns to refiner_results table (added 2026-06-19)
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE refiner_results ADD COLUMN work_type VARCHAR")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )
  tryCatch(
    {
      dbExecute(con, "ALTER TABLE refiner_results ADD COLUMN work_type_crossref VARCHAR")
    },
    error = function(e) {
      # Column already exists, ignore
    }
  )

  # Migration: Fix retraction_date column type (DATE -> VARCHAR) if needed
  # This handles the case where the table was created with DATE type
  tryCatch(
    {
      # Check if table exists and has wrong column type
      col_info <- dbGetQuery(
        con,
        "
      SELECT data_type FROM information_schema.columns
      WHERE table_name = 'retracted_papers' AND column_name = 'retraction_date'
    "
      )
      if (nrow(col_info) > 0 && col_info$data_type[1] == "DATE") {
        message("[db_migration] Recreating retracted_papers table with VARCHAR date column")
        dbExecute(con, "DROP TABLE IF EXISTS retracted_papers")
        dbExecute(
          con,
          "
        CREATE TABLE retracted_papers (
          doi VARCHAR PRIMARY KEY,
          title VARCHAR,
          retraction_date VARCHAR,
          reason VARCHAR,
          updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
      "
        )
        # Also clear the cache meta so it gets refreshed
        dbExecute(con, "DELETE FROM quality_cache_meta WHERE source = 'retraction_watch'")
      }
    },
    error = function(e) {
      # Table doesn't exist or other issue, ignore
    }
  )
}

#' Create a new notebook
#' @param con DuckDB connection
#' @param name Notebook name
#' @param type "document" or "search"
#' @param search_query Query string (for search notebooks)
#' @param search_filters Filter list (for search notebooks)
#' @return Notebook ID
create_notebook <- function(con, name, type, search_query = NULL, search_filters = NULL) {
  id <- uuid::UUIDgenerate()

  # Convert NULL to NA for database binding (NULL has length 0, NA has length 1)
  search_query_val <- if (is.null(search_query)) NA_character_ else search_query
  filters_json <- if (!is.null(search_filters)) jsonlite::toJSON(search_filters, auto_unbox = TRUE) else NA_character_

  dbExecute(
    con,
    "
    INSERT INTO notebooks (id, name, type, search_query, search_filters)
    VALUES (?, ?, ?, ?, ?)
  ",
    list(id, name, type, search_query_val, filters_json)
  )

  id
}

#' List all notebooks
#' @param con DuckDB connection
#' @return Data frame of notebooks
list_notebooks <- function(con) {
  dbGetQuery(con, "SELECT * FROM notebooks ORDER BY created_at DESC")
}

#' Get a single notebook by ID
#' @param con DuckDB connection
#' @param id Notebook ID
#' @return Single row data frame or NULL
get_notebook <- function(con, id) {
  result <- dbGetQuery(con, "SELECT * FROM notebooks WHERE id = ?", list(id))
  if (nrow(result) == 0) {
    return(NULL)
  }
  result
}

#' Delete a notebook and its contents
#' @param con DuckDB connection
#' @param id Notebook ID
delete_notebook <- function(con, id) {
  # Delete import run items for runs in this notebook
  dbExecute(
    con,
    "
    DELETE FROM import_run_items WHERE run_id IN (
      SELECT id FROM import_runs WHERE notebook_id = ?
    )
  ",
    list(id)
  )

  # Delete import runs
  dbExecute(con, "DELETE FROM import_runs WHERE notebook_id = ?", list(id))

  # Delete citation audit results for runs in this notebook
  dbExecute(
    con,
    "
    DELETE FROM citation_audit_results WHERE run_id IN (
      SELECT id FROM citation_audit_runs WHERE notebook_id = ?
    )
  ",
    list(id)
  )

  # Delete citation audit runs
  dbExecute(con, "DELETE FROM citation_audit_runs WHERE notebook_id = ?", list(id))

  # Delete refiner results for runs sourced from this notebook
  dbExecute(
    con,
    "
    DELETE FROM refiner_results WHERE run_id IN (
      SELECT id FROM refiner_runs WHERE source_notebook_id = ?
    )
  ",
    list(id)
  )

  # Delete refiner runs sourced from this notebook
  dbExecute(con, "DELETE FROM refiner_runs WHERE source_notebook_id = ?", list(id))

  # Delete chunks for documents in this notebook
  dbExecute(
    con,
    "
    DELETE FROM chunks WHERE source_id IN (
      SELECT id FROM documents WHERE notebook_id = ?
    )
  ",
    list(id)
  )

  # Delete chunks for abstracts in this notebook
  dbExecute(
    con,
    "
    DELETE FROM chunks WHERE source_id IN (
      SELECT id FROM abstracts WHERE notebook_id = ?
    )
  ",
    list(id)
  )

  # Delete figures (DB rows + files) for all documents in notebook
  dbExecute(con, "DELETE FROM document_figures WHERE notebook_id = ?", list(id))
  cleanup_figure_files(id)

  # Delete documents
  dbExecute(con, "DELETE FROM documents WHERE notebook_id = ?", list(id))

  # Delete abstracts
  dbExecute(con, "DELETE FROM abstracts WHERE notebook_id = ?", list(id))

  # Delete notebook
  dbExecute(con, "DELETE FROM notebooks WHERE id = ?", list(id))

  # Delete ragnar store file (Phase 21: silent cleanup on notebook deletion)
  # DB records deleted first - file deletion failure is recoverable (orphan cleanup)
  delete_notebook_store(id)
}

#' Create a document record
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param filename Original filename
#' @param filepath Storage path
#' @param full_text Extracted text
#' @param page_count Number of pages
#' @param title Optional paper title (from OpenAlex)
#' @param authors Optional authors JSON string (from OpenAlex)
#' @param year Optional publication year (from OpenAlex)
#' @param doi Optional DOI bare format e.g. 10.1234/example (from OpenAlex)
#' @param abstract_id Optional source abstract ID (for papers imported from search notebook)
#' @return Document ID
create_document <- function(
  con,
  notebook_id,
  filename,
  filepath,
  full_text,
  page_count,
  title = NA_character_,
  authors = NA_character_,
  year = NA_integer_,
  doi = NA_character_,
  abstract_id = NA_character_
) {
  id <- uuid::UUIDgenerate()

  dbExecute(
    con,
    "
    INSERT INTO documents (id, notebook_id, filename, filepath, full_text, page_count,
                           title, authors, year, doi, abstract_id)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  ",
    list(id, notebook_id, filename, filepath, full_text, page_count, title, authors, year, doi, abstract_id)
  )

  id
}

#' List documents in a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Data frame of documents
list_documents <- function(con, notebook_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM documents WHERE notebook_id = ? ORDER BY created_at DESC
  ",
    list(notebook_id)
  )
}

#' Get a single document by ID
#' @param con DuckDB connection
#' @param id Document ID
#' @return Single row data frame or NULL
get_document <- function(con, id) {
  result <- dbGetQuery(con, "SELECT * FROM documents WHERE id = ?", list(id))
  if (nrow(result) == 0) {
    return(NULL)
  }
  result
}

#' Delete a document
#' @param con DuckDB connection
#' @param id Document ID
delete_document <- function(con, id) {
  dbExecute(con, "DELETE FROM chunks WHERE source_id = ?", list(id))

  # Delete figure rows and files (Stage 2: PDF Image Pipeline)
  doc <- get_document(con, id)
  if (!is.null(doc)) {
    dbExecute(con, "DELETE FROM document_figures WHERE document_id = ?", list(id))
    cleanup_figure_files(doc$notebook_id, id)
  }

  dbExecute(con, "DELETE FROM documents WHERE id = ?", list(id))
}

#' Create a chunk record
#' @param con DuckDB connection
#' @param source_id Document or abstract ID
#' @param source_type "document" or "abstract"
#' @param chunk_index Chunk position
#' @param content Chunk text
#' @param embedding Vector embedding (optional)
#' @param page_number Page number (optional)
#' @param section_hint Section classification hint (optional, default "general")
#' @param page_range Full page range label for citations (optional)
#' @return Chunk ID
create_chunk <- function(
  con,
  source_id,
  source_type,
  chunk_index,
  content,
  embedding = NULL,
  page_number = NULL,
  section_hint = "general",
  page_range = NULL
) {
  id <- uuid::UUIDgenerate()

  # Convert NULL to NA for proper DBI binding
  page_num <- if (is.null(page_number)) NA_integer_ else as.integer(page_number)
  section_hint_val <- if (is.null(section_hint)) "general" else as.character(section_hint)
  page_range_val <- if (is.null(page_range)) {
    if (is.na(page_num)) NA_character_ else as.character(page_num)
  } else {
    as.character(page_range)
  }

  dbExecute(
    con,
    "
    INSERT INTO chunks (id, source_id, source_type, chunk_index, content, page_number, section_hint, page_range)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  ",
    list(id, source_id, source_type, as.integer(chunk_index), content, page_num, section_hint_val, page_range_val)
  )

  id
}

#' List chunks for a source
#' @param con DuckDB connection
#' @param source_id Document or abstract ID
#' @return Data frame of chunks
list_chunks <- function(con, source_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM chunks WHERE source_id = ? ORDER BY chunk_index
  ",
    list(source_id)
  )
}

#' Create an abstract record
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param paper_id OpenAlex paper ID
#' @param title Paper title
#' @param authors List of author names
#' @param abstract Abstract text
#' @param year Publication year
#' @param venue Publication venue
#' @param pdf_url URL to PDF
#' @param keywords Character vector of keywords (optional)
#' @param work_type OpenAlex work type (e.g., "article", "review", "preprint")
#' @param work_type_crossref Crossref work type (e.g., "journal-article", "posted-content")
#' @param oa_status Open access status (e.g., "gold", "green", "hybrid", "bronze", "closed")
#' @param is_oa Boolean indicating if paper is open access
#' @param cited_by_count Number of citations this paper has received
#' @param referenced_works_count Number of references in this paper
#' @param fwci Field-weighted citation impact
#' @param doi Digital Object Identifier (DOI) in bare format (optional)
#' @return Abstract ID
create_abstract <- function(
  con,
  notebook_id,
  paper_id,
  title,
  authors,
  abstract,
  year,
  venue,
  pdf_url,
  keywords = NULL,
  work_type = NULL,
  work_type_crossref = NULL,
  oa_status = NULL,
  is_oa = FALSE,
  cited_by_count = 0,
  referenced_works_count = 0,
  fwci = NULL,
  doi = NULL
) {
  id <- uuid::UUIDgenerate()

  # Handle edge cases — guard against pre-encoded JSON strings to prevent
  # double-encoding (e.g., when authors arrive already serialized from DB)
  authors_json <- if (is.null(authors) || length(authors) == 0) {
    "[]"
  } else if (is.character(authors) && length(authors) == 1 && jsonlite::validate(authors)) {
    authors
  } else {
    jsonlite::toJSON(authors, auto_unbox = TRUE)
  }

  # Convert NULL/empty to NA for proper binding
  abstract_val <- if (is.null(abstract) || (is.character(abstract) && is.na(abstract))) NA_character_ else abstract
  year_val <- if (is.null(year) || (is.numeric(year) && is.na(year))) NA_integer_ else as.integer(year)
  venue_val <- if (is.null(venue) || (is.character(venue) && is.na(venue))) NA_character_ else venue
  pdf_url_val <- if (is.null(pdf_url) || (is.character(pdf_url) && is.na(pdf_url))) NA_character_ else pdf_url

  # Convert keywords to JSON (empty array if NULL)
  keywords_json <- if (is.null(keywords) || length(keywords) == 0) {
    "[]"
  } else {
    jsonlite::toJSON(keywords, auto_unbox = FALSE)
  }

  # Convert work_type fields to NA if NULL
  work_type_val <- if (is.null(work_type) || (is.character(work_type) && is.na(work_type))) NA_character_ else work_type
  work_type_crossref_val <- if (
    is.null(work_type_crossref) || (is.character(work_type_crossref) && is.na(work_type_crossref))
  ) {
    NA_character_
  } else {
    work_type_crossref
  }

  # Convert OA and citation fields
  oa_status_val <- if (is.null(oa_status) || (is.character(oa_status) && is.na(oa_status))) NA_character_ else oa_status
  is_oa_val <- if (is.null(is_oa)) FALSE else as.logical(is_oa)
  cited_by_count_val <- if (is.null(cited_by_count) || is.na(cited_by_count)) 0L else as.integer(cited_by_count)
  referenced_works_count_val <- if (is.null(referenced_works_count) || is.na(referenced_works_count)) {
    0L
  } else {
    as.integer(referenced_works_count)
  }
  fwci_val <- if (is.null(fwci) || (is.numeric(fwci) && is.na(fwci))) NA_real_ else as.numeric(fwci)

  # Normalize DOI to bare format for storage
  doi_val <- if (is.null(doi) || is.na(doi) || doi == "") NA_character_ else normalize_doi_bare(doi)

  dbExecute(
    con,
    "
    INSERT INTO abstracts (id, notebook_id, paper_id, title, authors, abstract, keywords, year, venue, pdf_url, work_type, work_type_crossref, oa_status, is_oa, cited_by_count, referenced_works_count, fwci, doi)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  ",
    list(
      id,
      notebook_id,
      paper_id,
      title,
      authors_json,
      abstract_val,
      keywords_json,
      year_val,
      venue_val,
      pdf_url_val,
      work_type_val,
      work_type_crossref_val,
      oa_status_val,
      is_oa_val,
      cited_by_count_val,
      referenced_works_count_val,
      fwci_val,
      doi_val
    )
  )

  id
}

#' Delete an abstract and its chunks
#' @param con DuckDB connection
#' @param id Abstract ID
delete_abstract <- function(con, id) {
  # Delete chunks first (foreign key-like behavior)
  dbExecute(con, "DELETE FROM chunks WHERE source_id = ?", list(id))
  # Delete the abstract
  dbExecute(con, "DELETE FROM abstracts WHERE id = ?", list(id))
}

#' Get DOI backfill status
#'
#' Returns counts of papers with/without DOIs for progress tracking.
#'
#' @param con DuckDB connection
#' @return List with total_papers, missing_doi, has_doi counts
get_doi_backfill_status <- function(con) {
  # Count all abstracts
  total <- dbGetQuery(con, "SELECT COUNT(*) as count FROM abstracts")$count

  # Count abstracts with DOI
  has_doi <- dbGetQuery(con, "SELECT COUNT(*) as count FROM abstracts WHERE doi IS NOT NULL")$count

  # Count abstracts missing DOI (only those with OpenAlex paper_id)
  missing_doi <- dbGetQuery(
    con,
    "
    SELECT COUNT(*) as count
    FROM abstracts
    WHERE doi IS NULL AND paper_id LIKE 'W%'
  "
  )$count

  list(
    total_papers = total,
    has_doi = has_doi,
    missing_doi = missing_doi
  )
}

#' Backfill DOIs for existing papers
#'
#' Fetches DOIs from OpenAlex API for papers that have NULL DOI.
#' Processes in batches to avoid overwhelming the API.
#'
#' @param con DuckDB connection
#' @param email Email for OpenAlex API (polite pool)
#' @param api_key OpenAlex API key (optional)
#' @param batch_size Number of papers to process per batch (default 50)
#' @return Number of papers updated with DOI
backfill_dois <- function(con, email, api_key = NULL, batch_size = 50) {
  # Get papers missing DOI (only those with valid OpenAlex paper_id)
  papers <- dbGetQuery(
    con,
    "
    SELECT id, paper_id
    FROM abstracts
    WHERE doi IS NULL AND paper_id LIKE 'W%'
    LIMIT ?
  ",
    list(as.integer(batch_size))
  )

  if (nrow(papers) == 0) {
    return(0)
  }

  # Build pipe-separated OpenAlex filter for batch lookup
  openalex_ids <- paste(papers$paper_id, collapse = "|")
  filter_str <- paste0("openalex_id:", openalex_ids)

  # Fetch works from OpenAlex
  tryCatch(
    {
      req <- build_openalex_request("works", email, api_key)
      req <- req |>
        req_url_query(
          filter = filter_str,
          per_page = batch_size
        )

      resp <- req_perform(req)
      body <- resp_body_json(resp)

      if (is.null(body$results) || length(body$results) == 0) {
        return(0)
      }

      # Update DOIs in database
      update_count <- 0
      for (work in body$results) {
        if (is.null(work$id) || is.null(work$doi)) {
          next
        }

        # Extract paper_id from OpenAlex URL (e.g., "https://openalex.org/W123" -> "W123")
        work_id <- gsub("^https://openalex.org/", "", work$id)

        # Extract and normalize DOI
        doi_raw <- gsub("^https://doi.org/", "", work$doi)
        doi_normalized <- normalize_doi_bare(doi_raw)

        if (is.na(doi_normalized)) {
          next
        }

        # Update database
        dbExecute(con, "UPDATE abstracts SET doi = ? WHERE paper_id = ?", list(doi_normalized, work_id))
        update_count <- update_count + 1
      }

      return(update_count)
    },
    error = function(e) {
      warning("[backfill_dois] API error: ", e$message)
      return(0)
    }
  )
}

#' List abstracts in a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param sort_by Sort order (one of: "year", "cited_by_count", "fwci", "referenced_works_count")
#' @return Data frame of abstracts
list_abstracts <- function(con, notebook_id, sort_by = "year") {
  # Validate sort_by against enum to prevent SQL injection
  valid_sorts <- c("cited_by_count", "fwci", "referenced_works_count", "year")
  if (!sort_by %in% valid_sorts) {
    sort_by <- "year"
  }

  order_clause <- switch(
    sort_by,
    cited_by_count = "cited_by_count DESC NULLS LAST",
    fwci = "fwci DESC NULLS LAST",
    referenced_works_count = "referenced_works_count DESC NULLS LAST",
    year = "year DESC, created_at DESC",
    "year DESC, created_at DESC"
  )

  dbGetQuery(
    con,
    sprintf(
      "
    SELECT * FROM abstracts WHERE notebook_id = ? ORDER BY %s
  ",
      order_clause
    ),
    list(notebook_id)
  )
}

#' Save a setting to the database
#' @param con DuckDB connection
#' @param key Setting key
#' @param value Setting value
save_db_setting <- function(con, key, value) {
  value_json <- jsonlite::toJSON(value, auto_unbox = TRUE)
  dbExecute(
    con,
    "
    INSERT INTO settings (key, value) VALUES (?, ?)
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
  ",
    list(key, value_json)
  )
}

#' Get a setting from the database
#' @param con DuckDB connection
#' @param key Setting key
#' @return Setting value or NULL
get_db_setting <- function(con, key) {
  result <- dbGetQuery(con, "SELECT value FROM settings WHERE key = ?", list(key))
  if (nrow(result) == 0) {
    return(NULL)
  }
  jsonlite::fromJSON(result$value[1])
}

#' Hash abstract text for refiner embedding cache invalidation
#' @param abstract_text Character abstract text
#' @return Stable hash string
hash_refiner_abstract <- function(abstract_text) {
  rlang::hash(enc2utf8(abstract_text %||% ""))
}

#' Serialize an embedding vector for DuckDB storage
#' @param embedding Numeric vector
#' @return JSON string
serialize_embedding <- function(embedding) {
  jsonlite::toJSON(as.numeric(embedding), auto_unbox = FALSE)
}

#' Deserialize an embedding vector from DuckDB storage
#' @param embedding_json JSON string
#' @return Numeric vector
deserialize_embedding <- function(embedding_json) {
  as.numeric(jsonlite::fromJSON(embedding_json))
}

#' Get cached refiner embeddings for a set of papers
#'
#' @param con DuckDB connection
#' @param paper_ids Character vector of paper IDs
#' @param embed_model Embedding model ID
#' @param abstract_hashes Optional named character vector paper_id -> hash
#' @return Data frame with paper_id, embed_model, abstract_hash, embedding
get_refiner_embedding_cache <- function(con, paper_ids, embed_model, abstract_hashes = NULL) {
  if (length(paper_ids) == 0) {
    return(data.frame(
      paper_id = character(0),
      embed_model = character(0),
      abstract_hash = character(0),
      embedding = character(0),
      stringsAsFactors = FALSE
    ))
  }

  has_table <- tryCatch(DBI::dbExistsTable(con, "refiner_embedding_cache"), error = function(e) FALSE)
  if (!has_table) {
    return(data.frame(
      paper_id = character(0),
      embed_model = character(0),
      abstract_hash = character(0),
      embedding = character(0),
      stringsAsFactors = FALSE
    ))
  }

  placeholders <- paste(rep("?", length(paper_ids)), collapse = ", ")
  cached <- dbGetQuery(
    con,
    sprintf(
      "
    SELECT paper_id, embed_model, abstract_hash, embedding
    FROM refiner_embedding_cache
    WHERE embed_model = ? AND paper_id IN (%s)
  ",
      placeholders
    ),
    c(list(embed_model), as.list(paper_ids))
  )

  if (!is.null(abstract_hashes) && nrow(cached) > 0) {
    expected_hashes <- unname(abstract_hashes[cached$paper_id])
    cached <- cached[!is.na(expected_hashes) & cached$abstract_hash == expected_hashes, , drop = FALSE]
  }

  cached
}

#' Save refiner embeddings to cache
#'
#' @param con DuckDB connection
#' @param cache_df Data frame with paper_id, embed_model, abstract_hash, embedding
#' @return Number of cached rows written
save_refiner_embedding_cache <- function(con, cache_df) {
  if (is.null(cache_df) || nrow(cache_df) == 0) {
    return(invisible(0L))
  }

  for (i in seq_len(nrow(cache_df))) {
    DBI::dbExecute(
      con,
      "
      INSERT INTO refiner_embedding_cache (
        paper_id, embed_model, abstract_hash, embedding
      ) VALUES (?, ?, ?, ?)
      ON CONFLICT (paper_id, embed_model) DO UPDATE SET
        abstract_hash = EXCLUDED.abstract_hash,
        embedding = EXCLUDED.embedding
    ",
      list(
        as.character(cache_df$paper_id[i]),
        as.character(cache_df$embed_model[i]),
        as.character(cache_df$abstract_hash[i]),
        as.character(cache_df$embedding[i])
      )
    )
  }

  invisible(nrow(cache_df))
}

# --- Provider CRUD ---

#' Save or update a provider
#'
#' @param con DuckDB connection
#' @param id Provider ID (e.g., "ollama-local")
#' @param name Human-readable name
#' @param base_url Base URL for the OpenAI-compatible API
#' @param api_key Optional API key (NULL for local providers)
#' @param provider_type Provider type: "openrouter" or "openai-compatible"
#' @param timeout_chat Timeout in seconds for chat completions
#' @param timeout_embed Timeout in seconds for embeddings
#' @return The provider ID
save_provider <- function(
  con,
  id,
  name,
  base_url,
  api_key = NULL,
  provider_type = "openai-compatible",
  timeout_chat = 300L,
  timeout_embed = 600L
) {
  has_table <- tryCatch(DBI::dbExistsTable(con, "providers"), error = function(e) FALSE)
  if (!has_table) {
    return(id)
  }

  # DuckDB can't bind NULL in param lists — use NA_character_ for NULL api_key
  api_key_val <- if (is.null(api_key)) NA_character_ else api_key

  dbExecute(
    con,
    "
    INSERT INTO providers (id, name, base_url, api_key, provider_type, timeout_chat, timeout_embed)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT (id) DO UPDATE SET
      name = EXCLUDED.name,
      base_url = EXCLUDED.base_url,
      api_key = EXCLUDED.api_key,
      provider_type = EXCLUDED.provider_type,
      timeout_chat = EXCLUDED.timeout_chat,
      timeout_embed = EXCLUDED.timeout_embed
  ",
    list(id, name, base_url, api_key_val, provider_type, as.integer(timeout_chat), as.integer(timeout_embed))
  )

  id
}

#' Get all providers
#'
#' @param con DuckDB connection
#' @return Data frame of providers (empty if table doesn't exist yet)
get_providers <- function(con) {
  has_table <- tryCatch(DBI::dbExistsTable(con, "providers"), error = function(e) FALSE)
  if (!has_table) {
    return(data.frame(
      id = character(),
      name = character(),
      base_url = character(),
      api_key = character(),
      provider_type = character(),
      timeout_chat = integer(),
      timeout_embed = integer(),
      is_default = logical(),
      created_at = character(),
      stringsAsFactors = FALSE
    ))
  }

  dbGetQuery(con, "SELECT * FROM providers ORDER BY is_default DESC, name ASC")
}

#' Get a single provider by ID
#'
#' @param con DuckDB connection
#' @param id Provider ID
#' @return Named list of provider fields, or NULL if not found
get_provider <- function(con, id) {
  has_table <- tryCatch(DBI::dbExistsTable(con, "providers"), error = function(e) FALSE)
  if (!has_table) {
    return(NULL)
  }

  row <- dbGetQuery(con, "SELECT * FROM providers WHERE id = ?", list(id))
  if (nrow(row) == 0) {
    return(NULL)
  }

  as.list(row[1, ])
}

#' Delete a provider
#'
#' @param con DuckDB connection
#' @param id Provider ID to delete
#' @return logical — TRUE if deleted, FALSE if not found or is default
delete_provider <- function(con, id) {
  has_table <- tryCatch(DBI::dbExistsTable(con, "providers"), error = function(e) FALSE)
  if (!has_table) {
    return(FALSE)
  }

  # Don't allow deleting the default provider
  provider <- get_provider(con, id)
  if (is.null(provider)) {
    return(FALSE)
  }
  if (isTRUE(provider$is_default)) {
    stop("Cannot delete the default provider '", provider$name, "'")
  }

  rows_affected <- dbExecute(con, "DELETE FROM providers WHERE id = ?", list(id))
  rows_affected > 0
}

#' Build a provider_config from a stored provider row
#'
#' @param provider_row Named list or single-row data.frame from get_provider/get_providers
#' @param api_key_override Optional API key override (e.g., from settings for OpenRouter)
#' @return provider_config object
provider_row_to_config <- function(provider_row, api_key_override = NULL) {
  api_key <- api_key_override %||% provider_row$api_key
  create_provider_config(
    name = provider_row$name,
    base_url = provider_row$base_url,
    api_key = api_key,
    provider_type = provider_row$provider_type,
    timeout_chat = provider_row$timeout_chat %||% 300L,
    timeout_embed = provider_row$timeout_embed %||% 600L
  )
}

#' Update a notebook's search query and filters
#' @param con DuckDB connection
#' @param id Notebook ID
#' @param search_query New search query (NULL to keep existing)
#' @param search_filters New filter list (NULL to keep existing)
#' @param excluded_paper_ids Character vector of paper IDs to exclude (NULL to keep existing)
#' @return TRUE on success
update_notebook <- function(con, id, search_query = NULL, search_filters = NULL, excluded_paper_ids = NULL) {
  # Build dynamic update
  updates <- c()
  params <- list()

  if (!is.null(search_query)) {
    updates <- c(updates, "search_query = ?")
    params <- c(params, list(search_query))
  }

  if (!is.null(search_filters)) {
    filters_json <- jsonlite::toJSON(search_filters, auto_unbox = TRUE)
    updates <- c(updates, "search_filters = ?")
    params <- c(params, list(filters_json))
  }

  if (!is.null(excluded_paper_ids)) {
    excluded_json <- jsonlite::toJSON(excluded_paper_ids, auto_unbox = FALSE)
    updates <- c(updates, "excluded_paper_ids = ?")
    params <- c(params, list(excluded_json))
  }

  if (length(updates) == 0) {
    return(TRUE)
  }

  # Always update timestamp
  updates <- c(updates, "updated_at = CURRENT_TIMESTAMP")

  sql <- paste0("UPDATE notebooks SET ", paste(updates, collapse = ", "), " WHERE id = ?")
  params <- c(params, list(id))

  dbExecute(con, sql, params)
  TRUE
}

#' Get all chunks for specific documents with source info
#' @param con DuckDB connection
#' @param document_ids Vector of document IDs
#' @return Data frame of chunks with document metadata
get_chunks_for_documents <- function(con, document_ids) {
  if (length(document_ids) == 0) {
    return(data.frame(
      id = character(),
      source_id = character(),
      chunk_index = integer(),
      content = character(),
      page_number = integer(),
      page_range = character(),
      doc_name = character(),
      stringsAsFactors = FALSE
    ))
  }

  # Build parameterized query
  placeholders <- paste(rep("?", length(document_ids)), collapse = ", ")
  query <- sprintf(
    "
    SELECT
      c.id,
      c.source_id,
      c.chunk_index,
      c.content,
      c.page_number,
      c.page_range,
      d.filename as doc_name
    FROM chunks c
    JOIN documents d ON c.source_id = d.id
    WHERE c.source_id IN (%s)
    ORDER BY d.filename, c.chunk_index
  ",
    placeholders
  )

  dbGetQuery(con, query, as.list(document_ids))
}

#' Search chunks using ragnar's hybrid VSS + BM25 retrieval
#'
#' Uses ragnar's vector similarity search combined with BM25 text matching
#' for improved retrieval quality.
#'
#' @param con DuckDB connection (for metadata lookup)
#' @param query Text query to search for
#' @param notebook_id Limit to specific notebook
#' @param limit Number of final results
#' @param candidate_limit Number of post-filter candidates to expose to rerank
#' @param ragnar_store Optional RagnarStore object (created if NULL)
#' @param ragnar_store_path Path to ragnar store database (NULL to derive from notebook_id)
#' @param section_filter Optional character vector of section hints to filter by (e.g., c("conclusion", "future_work"))
#' @return Data frame of matching chunks with source info
rerank_retrieval_candidates <- function(
  results,
  query,
  limit,
  provider = NULL,
  config = NULL,
  rerank_context = "background"
) {
  if (!is.data.frame(results) || nrow(results) == 0) {
    return(results)
  }
  if (is.null(provider) || is.null(provider$api_key) || isTRUE(is.na(provider$api_key)) || !nzchar(provider$api_key)) {
    return(head(results, limit))
  }
  if (
    exists("get_setting", mode = "function") &&
      isFALSE(get_setting(config, "app", "rerank"))
  ) {
    return(head(results, limit))
  }
  if (!exists("rerank", mode = "function")) {
    message("[search_chunks_hybrid] rerank() unavailable; using RRF order")
    return(head(results, limit))
  }

  coalesce <- function(x, y) {
    if (is.null(x) || length(x) == 0 || is.na(x) || !nzchar(x)) y else x
  }
  rerank_model <- tryCatch(
    {
      if (exists("resolve_model_for_operation", mode = "function")) {
        resolve_model_for_operation(config, "rerank")
      } else {
        if (exists("get_setting", mode = "function")) {
          coalesce(get_setting(config, "defaults", "rerank_model"), "cohere/rerank-4-fast")
        } else {
          "cohere/rerank-4-fast"
        }
      }
    },
    error = function(e) {
      if (exists("get_setting", mode = "function")) {
        coalesce(get_setting(config, "defaults", "rerank_model"), "cohere/rerank-4-fast")
      } else {
        "cohere/rerank-4-fast"
      }
    }
  )

  documents <- vapply(
    seq_len(nrow(results)),
    function(i) {
      source_type <- if ("source_type" %in% names(results)) results$source_type[i] else NA_character_
      source_id <- if ("source_id" %in% names(results)) results$source_id[i] else NA_character_
      source_bits <- c(
        source_type,
        source_id,
        if ("page_range" %in% names(results) && !is.na(results$page_range[i])) {
          paste0("pages ", results$page_range[i])
        } else {
          NA_character_
        },
        if ("section_hint" %in% names(results) && !is.na(results$section_hint[i])) {
          paste0("section ", results$section_hint[i])
        } else {
          NA_character_
        }
      )
      source_bits <- source_bits[!is.na(source_bits) & nzchar(source_bits)]
      paste0("[", paste(source_bits, collapse = " | "), "]\n", results$content[i])
    },
    character(1)
  )

  ranked <- rerank(provider$api_key, rerank_model, query, documents, top_n = limit)
  fallback <- isTRUE(attr(ranked, "rerank_fallback"))
  error_message <- attr(ranked, "rerank_error")

  valid_rows <- which(!is.na(ranked$index) & ranked$index >= 1L & ranked$index <= nrow(results))
  valid_idx <- ranked$index[valid_rows]
  if (length(valid_idx) == 0) {
    out <- head(results, limit)
    attr(out, "rerank_fallback") <- TRUE
    attr(out, "rerank_error") <- coalesce(error_message, "Rerank returned no valid indices")
    return(out)
  }

  out <- results[valid_idx, , drop = FALSE]
  out$rerank_score <- ranked$relevance_score[valid_rows]
  rownames(out) <- NULL
  attr(out, "rerank_fallback") <- fallback
  attr(out, "rerank_error") <- error_message

  if (fallback) {
    msg <- coalesce(error_message, "unknown rerank error")
    message("[search_chunks_hybrid] Rerank failed in ", rerank_context, "; using RRF order: ", msg)
  }

  out
}

search_chunks_hybrid <- function(
  con,
  query,
  notebook_id = NULL,
  limit = 12,
  candidate_limit = 40,
  ragnar_store = NULL,
  ragnar_store_path = NULL,
  section_filter = NULL,
  provider = NULL,
  embed_model = "openai/text-embedding-3-small",
  config = NULL,
  session_id = NULL,
  rerank_context = "background"
) {
  # Derive store path from notebook_id if not provided (Phase 22: per-notebook stores)
  if (is.null(ragnar_store_path) && !is.null(notebook_id)) {
    ragnar_store_path <- get_notebook_ragnar_path(notebook_id)
  }

  # Try ragnar search (connect only, don't create new store)
  if (!is.null(ragnar_store_path) && file.exists(ragnar_store_path)) {
    own_store <- is.null(ragnar_store)
    store <- ragnar_store %||% connect_ragnar_store(ragnar_store_path)

    # Attach embed function for query vectorization (ragnar_retrieve needs it)
    has_provider <- !is.null(provider)
    if (!is.null(store) && has_provider) {
      store@embed <- make_embed_function(provider, embed_model)
    }

    if (!is.null(store) && own_store) {
      on.exit(
        tryCatch(DBI::dbDisconnect(store@con, shutdown = TRUE), error = function(e) NULL),
        add = TRUE
      )
    }

    if (!is.null(store)) {
      # Debug: check chunk count in store
      chunk_count <- tryCatch(
        {
          DBI::dbGetQuery(store@con, "SELECT COUNT(*) as n FROM chunks")$n[1]
        },
        error = function(e) NA
      )
      message("[search_chunks_hybrid] Store has ", chunk_count, " chunks, provider present: ", has_provider)

      # Query reformulation: generate variants if enabled
      search_queries <- query
      if (!is.null(config) && has_provider) {
        reformulation_enabled <- tryCatch(
          get_db_setting(con, "rag_query_reformulation"),
          error = function(e) NULL
        )
        if (is.null(reformulation_enabled)) {
          reformulation_enabled <- get_setting(config, "app", "query_reformulation")
        }
        # Default to enabled (TRUE) when neither DB nor config specifies a value
        if (!isFALSE(reformulation_enabled)) {
          chat_model <- resolve_model_for_operation(config, "query_reformulation")
          search_queries <- tryCatch(
            {
              generate_query_variants(query, provider, chat_model, con, session_id)
            },
            error = function(e) {
              message("[search_chunks_hybrid] Query reformulation failed: ", e$message)
              query
            }
          )
          if (length(search_queries) > 1) {
            message("[search_chunks_hybrid] Reformulated into ", length(search_queries), " queries")
          }
        }
      }

      raw_top_k <- max(as.integer(candidate_limit) * 2L, as.integer(limit) * 2L)
      results <- tryCatch(
        {
          retrieve_with_ragnar(store, search_queries, top_k = raw_top_k, con = con)
        },
        error = function(e) {
          message("[search_chunks_hybrid] ragnar retrieve failed: ", e$message)
          NULL
        }
      )
      message(
        "[search_chunks_hybrid] retrieve returned ",
        if (is.null(results)) "NULL" else paste0(nrow(results), " rows")
      )

      if (!is.null(results) && nrow(results) > 0) {
        # Filter by notebook if specified
        if (!is.null(notebook_id)) {
          # Get stable document IDs and legacy filenames for this notebook
          notebook_docs <- dbGetQuery(
            con,
            "
            SELECT id, filename FROM documents WHERE notebook_id = ?
          ",
            list(notebook_id)
          )

          # Get abstract IDs for this notebook
          notebook_abstracts <- dbGetQuery(
            con,
            "
            SELECT id FROM abstracts WHERE notebook_id = ?
          ",
            list(notebook_id)
          )

          # Filter results to only include items from this notebook
          keep_rows <- vapply(
            seq_len(nrow(results)),
            function(i) {
              origin <- results$origin[i]
              source_type <- if ("source_type" %in% names(results)) results$source_type[i] else NA_character_
              source_id <- if ("source_id" %in% names(results)) results$source_id[i] else NA_character_
              if (identical(source_type, "abstract") || grepl("^abstract:", origin)) {
                # Extract abstract ID (strip prefix and any pipe-delimited metadata)
                abstract_id <- if (!is.na(source_id) && nzchar(source_id)) {
                  source_id
                } else {
                  sub("\\|.*$", "", sub("^abstract:", "", origin))
                }
                as.character(abstract_id) %in% as.character(notebook_abstracts$id)
              } else {
                if (!is.na(source_id) && nzchar(source_id)) {
                  return(as.character(source_id) %in% as.character(notebook_docs$id))
                }
                # Legacy fallback: check if document filename belongs to this notebook
                doc_name <- results$doc_name[i]
                !is.na(doc_name) && doc_name %in% notebook_docs$filename
              }
            },
            logical(1)
          )

          message("[search_chunks_hybrid] Filter: ", sum(keep_rows), "/", length(keep_rows), " rows kept")
          if (nrow(results) > 0) {
            message("[search_chunks_hybrid] Sample origin: ", results$origin[1])
            message("[search_chunks_hybrid] Sample doc_name: ", results$doc_name[1])
            message("[search_chunks_hybrid] DB filenames: ", paste(notebook_docs$filename, collapse = ", "))
          }
          results <- results[keep_rows, , drop = FALSE]
        }

        # Normalize section_filter: drop NA and empty strings (defensive guard)
        if (!is.null(section_filter)) {
          section_filter <- section_filter[!is.na(section_filter) & nzchar(section_filter)]
          if (length(section_filter) == 0) section_filter <- NULL
        }

        # Filter by section_hint if specified
        if (!is.null(section_filter) && nrow(results) > 0) {
          # Ragnar results may not have section_hint column, need to look it up from chunks table
          # Match by content to get section_hint
          if (!"section_hint" %in% names(results)) {
            # Query chunks table to get section_hint for matching content
            # Build a safe query using content matching
            content_list <- results$content
            if (length(content_list) > 0) {
              # Use first 100 chars of content for matching (more robust than full content)
              content_prefixes <- vapply(
                content_list,
                function(x) {
                  substr(as.character(x), 1, 100)
                },
                FUN.VALUE = character(1)
              )

              # Query chunks for section hints (graceful: if no section_hint column exists, this will fail gracefully)
              tryCatch(
                {
                  placeholders <- paste(rep("?", length(content_prefixes)), collapse = ", ")
                  section_hints <- dbGetQuery(
                    con,
                    sprintf(
                      "
                  SELECT DISTINCT substr(content, 1, 100) as content_prefix, section_hint
                  FROM chunks
                  WHERE substr(content, 1, 100) IN (%s)
                ",
                      placeholders
                    ),
                    as.list(content_prefixes)
                  )

                  # Add section_hint to results by matching prefixes
                  results$section_hint <- vapply(
                    seq_len(nrow(results)),
                    function(i) {
                      prefix <- substr(results$content[i], 1, 100)
                      match_idx <- which(section_hints$content_prefix == prefix)
                      if (length(match_idx) > 0) {
                        section_hints$section_hint[match_idx[1]]
                      } else {
                        "general" # Default if no match found
                      }
                    },
                    FUN.VALUE = character(1)
                  )
                },
                error = function(e) {
                  # If section_hint column doesn't exist yet, set all to "general" (graceful degradation)
                  message("[search_chunks_hybrid] section_hint column not found, skipping section filter")
                  results$section_hint <<- rep("general", nrow(results))
                }
              )
            }
          }

          # Now filter by section_hint
          if ("section_hint" %in% names(results)) {
            keep_sections <- results$section_hint %in% section_filter
            results <- results[keep_sections, , drop = FALSE]
          }
        }

        # Look up actual titles for abstract results
        if (nrow(results) > 0 && "abstract_title" %in% names(results)) {
          abstract_origins <- results$origin[grepl("^abstract:", results$origin)]
          if (length(abstract_origins) > 0) {
            abstract_ids <- sub("\\|.*$", "", sub("^abstract:", "", abstract_origins))
            # Fetch titles from database
            if (length(abstract_ids) > 0) {
              placeholders <- paste(rep("?", length(abstract_ids)), collapse = ", ")
              titles_df <- dbGetQuery(
                con,
                sprintf(
                  "
                SELECT id, title FROM abstracts WHERE id IN (%s)
              ",
                  placeholders
                ),
                as.list(abstract_ids)
              )

              # Update abstract_title for matching rows
              for (i in seq_len(nrow(results))) {
                if (grepl("^abstract:", results$origin[i])) {
                  abs_id <- sub("\\|.*$", "", sub("^abstract:", "", results$origin[i]))
                  # Explicit type coercion to ensure string comparison works
                  title_match <- titles_df$title[as.character(titles_df$id) == as.character(abs_id)]
                  if (length(title_match) > 0) {
                    results$abstract_title[i] <- title_match[1]
                  }
                }
              }
            }
          }
        }

        # Ensure consistent column names
        if (!"content" %in% names(results) && "text" %in% names(results)) {
          results$content <- results$text
        }

        # Candidate semantics: notebook and section filters apply before the
        # 40-candidate pool is finalized, then rerank chooses the final context.
        results <- head(results, candidate_limit)
        results <- rerank_retrieval_candidates(
          results,
          query = query,
          limit = limit,
          provider = provider,
          config = config,
          rerank_context = rerank_context
        )

        return(results)
      }
    }
  }

  # No store exists or search returned no results — return empty frame with ragnar column schema
  data.frame(
    id = character(),
    source_id = character(),
    source_type = character(),
    chunk_index = integer(),
    content = character(),
    page_number = integer(),
    page_range = character(),
    section_hint = character(),
    doc_name = character(),
    abstract_title = character(),
    stringsAsFactors = FALSE
  )
}

# ============================================================================
# Quality Filter Cache Functions
# ============================================================================

#' Get quality cache metadata
#' @param con DuckDB connection
#' @param source Source name (e.g., "predatory_publishers", "retraction_watch")
#' @return Data frame with last_updated and record_count, or NULL if not found
get_quality_cache_meta <- function(con, source = NULL) {
  if (is.null(source)) {
    dbGetQuery(con, "SELECT * FROM quality_cache_meta")
  } else {
    result <- dbGetQuery(con, "SELECT * FROM quality_cache_meta WHERE source = ?", list(source))
    if (nrow(result) == 0) {
      return(NULL)
    }
    result
  }
}

#' Update quality cache metadata
#' @param con DuckDB connection
#' @param source Source name
#' @param record_count Number of records
update_quality_cache_meta <- function(con, source, record_count) {
  # Use now() for DuckDB timestamp
  now_ts <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  dbExecute(
    con,
    "
    INSERT INTO quality_cache_meta (source, last_updated, record_count)
    VALUES (?, ?, ?)
    ON CONFLICT (source) DO UPDATE SET
      last_updated = EXCLUDED.last_updated,
      record_count = EXCLUDED.record_count
  ",
    list(source, now_ts, as.integer(record_count))
  )
}

#' Clear and repopulate predatory publishers cache
#' @param con DuckDB connection
#' @param publishers Data frame with 'name' column
#' @param normalize_fn Function to normalize names
#' @return Number of records inserted
cache_predatory_publishers <- function(con, publishers, normalize_fn) {
  message("[quality_cache] Caching ", nrow(publishers), " publishers...")

  # Clear existing data
  dbExecute(con, "DELETE FROM predatory_publishers")

  if (nrow(publishers) == 0) {
    return(0)
  }

  # Prepare data frame for bulk insert
  publishers_clean <- data.frame(
    id = seq_len(nrow(publishers)),
    name = as.character(publishers$name),
    name_normalized = vapply(publishers$name, normalize_fn, character(1)),
    updated_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    stringsAsFactors = FALSE
  )

  # Bulk insert
  dbWriteTable(con, "predatory_publishers", publishers_clean, append = TRUE)

  update_quality_cache_meta(con, "predatory_publishers", nrow(publishers))
  nrow(publishers)
}

#' Clear and repopulate predatory journals cache
#' @param con DuckDB connection
#' @param journals Data frame with 'name' column and optional 'is_hijacked'
#' @param normalize_fn Function to normalize names
#' @return Number of records inserted
cache_predatory_journals <- function(con, journals, normalize_fn) {
  message("[quality_cache] Caching ", nrow(journals), " journals...")

  # Clear existing data
  dbExecute(con, "DELETE FROM predatory_journals")

  if (nrow(journals) == 0) {
    return(0)
  }

  # Prepare data frame for bulk insert
  if (!"is_hijacked" %in% names(journals)) {
    journals$is_hijacked <- FALSE
  }

  journals_clean <- data.frame(
    id = seq_len(nrow(journals)),
    name = as.character(journals$name),
    name_normalized = vapply(journals$name, normalize_fn, character(1)),
    is_hijacked = as.logical(journals$is_hijacked),
    updated_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    stringsAsFactors = FALSE
  )

  # Bulk insert
  dbWriteTable(con, "predatory_journals", journals_clean, append = TRUE)

  update_quality_cache_meta(con, "predatory_journals", nrow(journals))
  nrow(journals)
}

#' Clear and repopulate retracted papers cache
#' @param con DuckDB connection
#' @param papers Data frame with 'doi', 'title', 'retraction_date', 'reason' columns
#' @return Number of records inserted
cache_retracted_papers <- function(con, papers) {
  message("[quality_cache] Starting retracted papers cache update...")

  # Clear existing data
  dbExecute(con, "DELETE FROM retracted_papers")

  if (nrow(papers) == 0) {
    message("[quality_cache] No papers to insert")
    return(0)
  }

  message("[quality_cache] Bulk inserting ", nrow(papers), " retracted papers...")

  # Prepare data frame with correct column types
  papers_clean <- data.frame(
    doi = as.character(papers$doi),
    title = as.character(papers$title),
    retraction_date = as.character(papers$retraction_date),
    reason = as.character(papers$reason),
    updated_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    stringsAsFactors = FALSE
  )

  # Remove duplicates by DOI (keep first occurrence)
  papers_clean <- papers_clean[!duplicated(papers_clean$doi), ]

  # Bulk insert using DuckDB's native support
  tryCatch(
    {
      # Use temporary table + INSERT to handle the primary key
      dbWriteTable(con, "retracted_papers_temp", papers_clean, overwrite = TRUE)

      dbExecute(
        con,
        "
      INSERT INTO retracted_papers (doi, title, retraction_date, reason, updated_at)
      SELECT doi, title, retraction_date, reason, updated_at
      FROM retracted_papers_temp
      ON CONFLICT (doi) DO NOTHING
    "
      )

      dbExecute(con, "DROP TABLE IF EXISTS retracted_papers_temp")

      inserted <- nrow(papers_clean)
      message("[quality_cache] Bulk insert completed: ", inserted, " records")
    },
    error = function(e) {
      message("[quality_cache] Bulk insert error: ", e$message)
      dbExecute(con, "DROP TABLE IF EXISTS retracted_papers_temp")
      stop(e)
    }
  )

  update_quality_cache_meta(con, "retraction_watch", inserted)
  inserted
}

#' Check if a DOI is in the retracted papers list
#' @param con DuckDB connection
#' @param doi DOI to check
#' @return TRUE if retracted, FALSE otherwise
is_paper_retracted <- function(con, doi) {
  if (is.null(doi) || is.na(doi) || doi == "") {
    return(FALSE)
  }

  result <- dbGetQuery(
    con,
    "
    SELECT 1 FROM retracted_papers WHERE doi = ? LIMIT 1
  ",
    list(doi)
  )

  nrow(result) > 0
}

#' Check if a journal name matches predatory journals list
#' @param con DuckDB connection
#' @param journal_name Journal name to check
#' @param normalize_fn Function to normalize names
#' @return TRUE if predatory, FALSE otherwise
is_journal_predatory <- function(con, journal_name, normalize_fn) {
  if (is.null(journal_name) || is.na(journal_name) || journal_name == "") {
    return(FALSE)
  }

  normalized <- normalize_fn(journal_name)

  result <- dbGetQuery(
    con,
    "
    SELECT 1 FROM predatory_journals WHERE name_normalized = ? LIMIT 1
  ",
    list(normalized)
  )

  nrow(result) > 0
}

#' Check if a publisher name matches predatory publishers list
#' @param con DuckDB connection
#' @param publisher_name Publisher name to check
#' @param normalize_fn Function to normalize names
#' @return TRUE if predatory, FALSE otherwise
is_publisher_predatory <- function(con, publisher_name, normalize_fn) {
  if (is.null(publisher_name) || is.na(publisher_name) || publisher_name == "") {
    return(FALSE)
  }

  normalized <- normalize_fn(publisher_name)

  result <- dbGetQuery(
    con,
    "
    SELECT 1 FROM predatory_publishers WHERE name_normalized = ? LIMIT 1
  ",
    list(normalized)
  )

  nrow(result) > 0
}

#' Get all predatory journal names (normalized) for in-memory matching
#' @param con DuckDB connection
#' @return Character vector of normalized journal names
get_predatory_journals_set <- function(con) {
  result <- dbGetQuery(con, "SELECT name_normalized FROM predatory_journals")
  result$name_normalized
}

#' Get all predatory publisher names (normalized) for in-memory matching
#' @param con DuckDB connection
#' @return Character vector of normalized publisher names
get_predatory_publishers_set <- function(con) {
  result <- dbGetQuery(con, "SELECT name_normalized FROM predatory_publishers")
  result$name_normalized
}

#' Get all retracted DOIs for in-memory matching
#' @param con DuckDB connection
#' @return Character vector of DOIs
get_retracted_dois_set <- function(con) {
  result <- dbGetQuery(con, "SELECT doi FROM retracted_papers")
  result$doi
}

# ============================================================================
# Topic Cache Functions (Phase 3 - Topic Explorer)
# ============================================================================

#' Cache topics data in DuckDB
#' @param con DuckDB connection
#' @param topics_df Data frame of topics from fetch_all_topics()
#' @return Number of records inserted
cache_topics <- function(con, topics_df) {
  message("[topic_cache] Caching ", nrow(topics_df), " topics...")

  # Clear existing data (full refresh strategy)
  dbExecute(con, "DELETE FROM topics")

  if (nrow(topics_df) == 0) {
    message("[topic_cache] No topics to insert")
    return(0)
  }

  # Prepare clean data frame with explicit type coercion
  topics_clean <- data.frame(
    topic_id = as.character(topics_df$topic_id),
    display_name = as.character(topics_df$display_name),
    description = as.character(topics_df$description),
    keywords = as.character(topics_df$keywords),
    works_count = as.integer(topics_df$works_count),
    domain_id = as.character(topics_df$domain_id),
    domain_name = as.character(topics_df$domain_name),
    field_id = as.character(topics_df$field_id),
    field_name = as.character(topics_df$field_name),
    subfield_id = as.character(topics_df$subfield_id),
    subfield_name = as.character(topics_df$subfield_name),
    updated_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    stringsAsFactors = FALSE
  )

  # Bulk insert using dbWriteTable
  dbWriteTable(con, "topics", topics_clean, append = TRUE)

  # Update cache metadata for freshness tracking
  update_quality_cache_meta(con, "openalex_topics", nrow(topics_clean))

  message("[topic_cache] Cached ", nrow(topics_clean), " topics successfully")
  nrow(topics_clean)
}

#' Get cached topics if fresh, empty data frame if stale or missing
#' @param con DuckDB connection
#' @param max_age_days Maximum cache age in days (default 30)
#' @return Data frame of topics or empty data frame if stale/missing
get_cached_topics <- function(con, max_age_days = 30) {
  # Check cache metadata
  cache_meta <- get_quality_cache_meta(con, "openalex_topics")

  if (is.null(cache_meta)) {
    message("[topic_cache] No cached topics found")
    return(data.frame(
      topic_id = character(),
      display_name = character(),
      description = character(),
      keywords = character(),
      works_count = integer(),
      domain_id = character(),
      domain_name = character(),
      field_id = character(),
      field_name = character(),
      subfield_id = character(),
      subfield_name = character(),
      updated_at = character(),
      stringsAsFactors = FALSE
    ))
  }

  # Check cache age
  last_updated <- as.POSIXct(cache_meta$last_updated[1])
  age_days <- as.numeric(difftime(Sys.time(), last_updated, units = "days"))

  if (age_days > max_age_days) {
    message("[topic_cache] Cache is stale (", round(age_days, 1), " days old)")
    return(data.frame(
      topic_id = character(),
      display_name = character(),
      description = character(),
      keywords = character(),
      works_count = integer(),
      domain_id = character(),
      domain_name = character(),
      field_id = character(),
      field_name = character(),
      subfield_id = character(),
      subfield_name = character(),
      updated_at = character(),
      stringsAsFactors = FALSE
    ))
  }

  # Cache is fresh, return topics
  message("[topic_cache] Returning cached topics (", round(age_days, 1), " days old)")
  dbGetQuery(
    con,
    "
    SELECT * FROM topics
    ORDER BY domain_name, field_name, subfield_name, display_name
  "
  )
}

#' Get hierarchy choices for Shiny selectInput
#' @param con DuckDB connection
#' @param level Hierarchy level: "domain", "field", "subfield", or "topic"
#' @param parent_id Parent ID to filter by (required for field, subfield, topic)
#' @return Named character vector suitable for selectInput
get_hierarchy_choices <- function(con, level = "domain", parent_id = NULL) {
  if (level == "domain") {
    # Get all unique domains
    result <- dbGetQuery(
      con,
      "
      SELECT DISTINCT domain_id, domain_name
      FROM topics
      WHERE domain_id IS NOT NULL
      ORDER BY domain_name
    "
    )

    if (nrow(result) == 0) {
      return(character(0))
    }

    # Return named vector: values are IDs, names are display names
    setNames(result$domain_id, result$domain_name)
  } else if (level == "field") {
    # Fields require a parent domain ID
    if (is.null(parent_id)) {
      return(character(0))
    }

    result <- dbGetQuery(
      con,
      "
      SELECT DISTINCT field_id, field_name
      FROM topics
      WHERE domain_id = ? AND field_id IS NOT NULL
      ORDER BY field_name
    ",
      list(parent_id)
    )

    if (nrow(result) == 0) {
      return(character(0))
    }

    setNames(result$field_id, result$field_name)
  } else if (level == "subfield") {
    # Subfields require a parent field ID
    if (is.null(parent_id)) {
      return(character(0))
    }

    result <- dbGetQuery(
      con,
      "
      SELECT DISTINCT subfield_id, subfield_name
      FROM topics
      WHERE field_id = ? AND subfield_id IS NOT NULL
      ORDER BY subfield_name
    ",
      list(parent_id)
    )

    if (nrow(result) == 0) {
      return(character(0))
    }

    setNames(result$subfield_id, result$subfield_name)
  } else if (level == "topic") {
    # Topics require a parent subfield ID
    if (is.null(parent_id)) {
      return(character(0))
    }

    result <- dbGetQuery(
      con,
      "
      SELECT topic_id, display_name, works_count
      FROM topics
      WHERE subfield_id = ?
      ORDER BY display_name
    ",
      list(parent_id)
    )

    if (nrow(result) == 0) {
      return(character(0))
    }

    # Format labels as "Name (N works)" with thousands separator
    labels <- sprintf("%s (%s works)", result$display_name, format(result$works_count, big.mark = ","))

    setNames(result$topic_id, labels)
  } else {
    # Invalid level
    return(character(0))
  }
}

# ============================================================================
# Blocked Journals Functions (Phase 8 - Journal Quality Controls)
# ============================================================================

#' Add a journal to the personal blocklist
#' @param con DuckDB connection
#' @param journal_name Journal name to block
#' @return TRUE on success
add_blocked_journal <- function(con, journal_name) {
  if (is.null(journal_name) || is.na(journal_name) || journal_name == "") {
    return(FALSE)
  }

  # Normalize name using quality_filter.R function
  journal_name_normalized <- normalize_name(journal_name)

  # Get next ID
  max_id_result <- dbGetQuery(con, "SELECT COALESCE(MAX(id), 0) as max_id FROM blocked_journals")
  next_id <- max_id_result$max_id[1] + 1

  # Insert using ON CONFLICT to prevent duplicates
  tryCatch(
    {
      dbExecute(
        con,
        "
      INSERT INTO blocked_journals (id, journal_name, journal_name_normalized)
      VALUES (?, ?, ?)
      ON CONFLICT (journal_name_normalized) DO NOTHING
    ",
        list(as.integer(next_id), journal_name, journal_name_normalized)
      )

      TRUE
    },
    error = function(e) {
      message("[db] Failed to add blocked journal: ", e$message)
      FALSE
    }
  )
}

#' Remove a journal from the blocklist
#' @param con DuckDB connection
#' @param id Journal ID to remove
#' @return TRUE on success
remove_blocked_journal <- function(con, id) {
  if (is.null(id) || is.na(id)) {
    return(FALSE)
  }

  dbExecute(con, "DELETE FROM blocked_journals WHERE id = ?", list(as.integer(id)))
  TRUE
}

#' List all blocked journals
#' @param con DuckDB connection
#' @return Data frame of blocked journals (id, journal_name, journal_name_normalized, added_at)
list_blocked_journals <- function(con) {
  dbGetQuery(
    con,
    "
    SELECT id, journal_name, journal_name_normalized, added_at
    FROM blocked_journals
    ORDER BY added_at DESC
  "
  )
}

#' Check if a journal is in the blocklist (single check)
#' @param con DuckDB connection
#' @param journal_name Journal name to check
#' @return TRUE if blocked, FALSE otherwise
is_journal_blocked <- function(con, journal_name) {
  if (is.null(journal_name) || is.na(journal_name) || journal_name == "") {
    return(FALSE)
  }

  journal_name_normalized <- normalize_name(journal_name)

  result <- dbGetQuery(
    con,
    "
    SELECT 1 FROM blocked_journals WHERE journal_name_normalized = ? LIMIT 1
  ",
    list(journal_name_normalized)
  )

  nrow(result) > 0
}

#' Get all blocked journal names (normalized) for batch matching
#' @param con DuckDB connection
#' @return Character vector of normalized journal names
get_blocked_journals_set <- function(con) {
  result <- dbGetQuery(con, "SELECT journal_name_normalized FROM blocked_journals")
  result$journal_name_normalized
}

# ============================================================================
# Citation Network Functions (Phase 12 - Citation Network Visualization)
# ============================================================================

#' Save a citation network to the database
#'
#' @param con DuckDB connection
#' @param id Network ID (generates UUID if NULL)
#' @param name Network name
#' @param seed_paper_id OpenAlex Work ID
#' @param seed_paper_title Seed paper title
#' @param direction Citation direction: "forward", "backward", or "both"
#' @param depth Number of hops (1-3)
#' @param node_limit Maximum nodes (25-200)
#' @param palette Color palette name
#' @param nodes_df Data frame with columns: paper_id, is_seed, title, authors, year, venue, doi, cited_by_count, x_position, y_position
#' @param edges_df Data frame with columns: from_paper_id, to_paper_id
#' @param seed_paper_ids Optional character vector of seed paper IDs (for multi-seed networks)
#' @param source_notebook_id Optional notebook ID that created this network
#' @return Network ID
save_network <- function(
  con,
  id = NULL,
  name,
  seed_paper_id,
  seed_paper_title,
  direction,
  depth,
  node_limit,
  palette,
  nodes_df,
  edges_df,
  seed_paper_ids = NULL,
  source_notebook_id = NULL
) {
  # Generate ID if not provided
  if (is.null(id)) {
    id <- uuid::UUIDgenerate()
  }

  # Handle seed_paper_ids: if provided, use it; otherwise wrap single seed_paper_id
  if (!is.null(seed_paper_ids)) {
    seed_ids_json <- jsonlite::toJSON(seed_paper_ids, auto_unbox = FALSE)
  } else {
    seed_ids_json <- jsonlite::toJSON(seed_paper_id, auto_unbox = FALSE)
  }

  # Insert network metadata
  dbExecute(
    con,
    "
    INSERT INTO citation_networks (id, name, seed_paper_id, seed_paper_title, direction, depth, node_limit, palette, seed_paper_ids, source_notebook_id)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  ",
    list(
      id,
      name,
      seed_paper_id,
      seed_paper_title,
      direction,
      as.integer(depth),
      as.integer(node_limit),
      palette,
      seed_ids_json,
      source_notebook_id %||% NA_character_
    )
  )

  # Prepare nodes for bulk insert
  if (nrow(nodes_df) > 0) {
    nodes_clean <- data.frame(
      network_id = id,
      paper_id = as.character(nodes_df$paper_id),
      is_seed = as.logical(nodes_df$is_seed),
      title = as.character(nodes_df$paper_title %||% nodes_df$title),
      authors = as.character(nodes_df$authors),
      year = as.integer(nodes_df$year),
      venue = as.character(nodes_df$venue),
      doi = as.character(nodes_df$doi),
      cited_by_count = as.integer(nodes_df$cited_by_count),
      x_position = as.numeric(nodes_df$x),
      y_position = as.numeric(nodes_df$y),
      is_overlap = as.logical(if (!is.null(nodes_df$is_overlap)) nodes_df$is_overlap else rep(FALSE, nrow(nodes_df))),
      community = as.character(
        if (!is.null(nodes_df$community)) nodes_df$community else rep(NA_character_, nrow(nodes_df))
      ),
      stringsAsFactors = FALSE
    )

    # Bulk insert nodes
    dbWriteTable(con, "network_nodes", nodes_clean, append = TRUE)
  }

  # Prepare edges for bulk insert
  if (nrow(edges_df) > 0) {
    edges_clean <- data.frame(
      network_id = id,
      from_paper_id = as.character(edges_df$from_paper_id),
      to_paper_id = as.character(edges_df$to_paper_id),
      stringsAsFactors = FALSE
    )

    # Bulk insert edges
    dbWriteTable(con, "network_edges", edges_clean, append = TRUE)
  }

  id
}

#' Load a citation network from the database
#'
#' @param con DuckDB connection
#' @param network_id Network ID
#' @return List with metadata, nodes, edges, or NULL if not found
load_network <- function(con, network_id) {
  # Load network metadata
  metadata <- dbGetQuery(
    con,
    "
    SELECT * FROM citation_networks WHERE id = ?
  ",
    list(network_id)
  )

  if (nrow(metadata) == 0) {
    return(NULL)
  }

  # Parse seed_paper_ids from JSON if present
  # Store as list-column to avoid data.frame dimension mismatch when vector length > 1
  if (!is.null(metadata$seed_paper_ids) && !is.na(metadata$seed_paper_ids)) {
    metadata$seed_paper_ids <- list(jsonlite::fromJSON(metadata$seed_paper_ids))
  } else {
    # Fallback: derive from single seed_paper_id for old networks
    metadata$seed_paper_ids <- list(metadata$seed_paper_id)
  }

  # Load nodes
  nodes <- dbGetQuery(
    con,
    "
    SELECT * FROM network_nodes WHERE network_id = ?
  ",
    list(network_id)
  )

  # Handle missing columns (old networks created before migration)
  if (!"is_overlap" %in% colnames(nodes)) {
    nodes$is_overlap <- FALSE
  }
  if (!"community" %in% colnames(nodes)) {
    nodes$community <- NA_character_
  }

  # Load edges
  edges <- dbGetQuery(
    con,
    "
    SELECT * FROM network_edges WHERE network_id = ?
  ",
    list(network_id)
  )

  list(
    metadata = metadata,
    nodes = nodes,
    edges = edges
  )
}

#' List all saved citation networks
#'
#' @param con DuckDB connection
#' @return Data frame with id, name, seed_paper_title, created_at
list_networks <- function(con) {
  dbGetQuery(
    con,
    "
    SELECT id, name, seed_paper_title, created_at
    FROM citation_networks
    ORDER BY updated_at DESC
  "
  )
}

#' Delete a citation network
#'
#' Manually deletes nodes and edges before deleting network
#' (DuckDB doesn't support CASCADE on foreign keys).
#'
#' @param con DuckDB connection
#' @param network_id Network ID
delete_network <- function(con, network_id) {
  # Delete nodes first
  dbExecute(con, "DELETE FROM network_nodes WHERE network_id = ?", list(network_id))

  # Delete edges
  dbExecute(con, "DELETE FROM network_edges WHERE network_id = ?", list(network_id))

  # Delete network metadata
  dbExecute(con, "DELETE FROM citation_networks WHERE id = ?", list(network_id))
}

#' Update network node positions
#'
#' Called after graph stabilization to save final layout.
#'
#' @param con DuckDB connection
#' @param network_id Network ID
#' @param nodes_df Data frame with paper_id, x_position, y_position columns
update_network_positions <- function(con, network_id, nodes_df) {
  if (nrow(nodes_df) == 0) {
    return(invisible(NULL))
  }

  # Update each node's position
  for (i in seq_len(nrow(nodes_df))) {
    dbExecute(
      con,
      "
      UPDATE network_nodes
      SET x_position = ?, y_position = ?
      WHERE network_id = ? AND paper_id = ?
    ",
      list(
        as.numeric(nodes_df$x_position[i]),
        as.numeric(nodes_df$y_position[i]),
        network_id,
        as.character(nodes_df$paper_id[i])
      )
    )
  }

  invisible(NULL)
}

# ============================================================================
# Year Range Filter Functions (Phase 17)
# ============================================================================

#' Get year distribution for papers in a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Data frame with columns year (INTEGER) and count (INTEGER)
get_year_distribution <- function(con, notebook_id) {
  result <- dbGetQuery(
    con,
    "
    SELECT year, COUNT(*) AS count
    FROM abstracts
    WHERE notebook_id = ? AND year IS NOT NULL
    GROUP BY year
    ORDER BY year
  ",
    list(notebook_id)
  )

  if (nrow(result) == 0) {
    return(data.frame(year = integer(), count = integer(), stringsAsFactors = FALSE))
  }

  result
}

#' Get count of papers with unknown (NULL) year
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Integer count
get_unknown_year_count <- function(con, notebook_id) {
  result <- dbGetQuery(
    con,
    "
    SELECT COUNT(*) AS n
    FROM abstracts
    WHERE notebook_id = ? AND year IS NULL
  ",
    list(notebook_id)
  )

  result$n[1]
}

#' Get year bounds (min and max) for papers in a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return List with min_year and max_year (defaults to 2000/2026 if no data)
get_year_bounds <- function(con, notebook_id) {
  result <- dbGetQuery(
    con,
    "
    SELECT
      COALESCE(MIN(year), 2000) AS min_year,
      COALESCE(MAX(year), 2026) AS max_year
    FROM abstracts
    WHERE notebook_id = ? AND year IS NOT NULL
  ",
    list(notebook_id)
  )

  list(
    min_year = result$min_year[1],
    max_year = result$max_year[1]
  )
}

# --- Phase 35: Bulk DOI Import Run Helpers ---

#' Create a new import run record
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param name User-provided or auto-generated run name
#' @param total_count Total number of DOIs in this run
#' @return Import run ID (UUID string)
create_import_run <- function(con, notebook_id, name, total_count, source = "doi_bulk") {
  id <- uuid::UUIDgenerate()
  dbExecute(
    con,
    "
    INSERT INTO import_runs (id, notebook_id, name, total_count, source)
    VALUES (?, ?, ?, ?, ?)
  ",
    list(id, notebook_id, name, as.integer(total_count), source)
  )
  id
}

#' Update import run counts after completion
#' @param con DuckDB connection
#' @param run_id Import run ID
#' @param imported_count Number of successfully imported papers
#' @param failed_count Number of failed DOIs
#' @param skipped_count Number of skipped duplicates
update_import_run_counts <- function(con, run_id, imported_count, failed_count, skipped_count) {
  dbExecute(
    con,
    "
    UPDATE import_runs
    SET imported_count = ?, failed_count = ?, skipped_count = ?
    WHERE id = ?
  ",
    list(as.integer(imported_count), as.integer(failed_count), as.integer(skipped_count), run_id)
  )
}

#' Create a per-DOI import result item
#' @param con DuckDB connection
#' @param run_id Import run ID
#' @param doi DOI string
#' @param status One of: 'success', 'not_found', 'api_error', 'malformed', 'duplicate'
#' @param error_reason Optional error reason string
#' @return Item ID (UUID string)
create_import_run_item <- function(con, run_id, doi, status, error_reason = NULL) {
  id <- uuid::UUIDgenerate()
  error_val <- if (is.null(error_reason) || (is.character(error_reason) && is.na(error_reason))) {
    NA_character_
  } else {
    error_reason
  }
  dbExecute(
    con,
    "
    INSERT INTO import_run_items (id, run_id, doi, status, error_reason)
    VALUES (?, ?, ?, ?, ?)
  ",
    list(id, run_id, doi, status, error_val)
  )
  id
}

#' Get all import runs for a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Data frame of import runs, ordered by created_at DESC
get_import_runs <- function(con, notebook_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM import_runs
    WHERE notebook_id = ?
    ORDER BY created_at DESC
  ",
    list(notebook_id)
  )
}

#' Get all items for an import run
#' @param con DuckDB connection
#' @param run_id Import run ID
#' @return Data frame of import run items
get_import_run_items <- function(con, run_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM import_run_items
    WHERE run_id = ?
    ORDER BY created_at ASC
  ",
    list(run_id)
  )
}

#' Delete an import run and its items
#' @param con DuckDB connection
#' @param run_id Import run ID
delete_import_run <- function(con, run_id) {
  # Delete items first (FK relationship)
  dbExecute(con, "DELETE FROM import_run_items WHERE run_id = ?", list(run_id))
  dbExecute(con, "DELETE FROM import_runs WHERE id = ?", list(run_id))
}

#' Get failed import items for retry (not_found and api_error only)
#' @param con DuckDB connection
#' @param run_id Import run ID
#' @return Data frame of retryable import items
get_failed_import_items <- function(con, run_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM import_run_items
    WHERE run_id = ? AND status IN ('not_found', 'api_error')
    ORDER BY created_at ASC
  ",
    list(run_id)
  )
}

# ============================================================================
# Citation Audit Functions (Phase 37)
# ============================================================================

#' Create a new citation audit run
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Run ID (UUID string)
create_audit_run <- function(con, notebook_id) {
  id <- uuid::UUIDgenerate()
  dbExecute(
    con,
    "
    INSERT INTO citation_audit_runs (id, notebook_id)
    VALUES (?, ?)
  ",
    list(id, notebook_id)
  )
  id
}

#' Update a citation audit run
#' @param con DuckDB connection
#' @param run_id Audit run ID
#' @param status Run status ('running', 'completed', 'failed', 'cancelled')
#' @param backward_count Number of backward references found (optional)
#' @param forward_count Number of forward citations found (optional)
#' @param missing_found Number of missing papers found (optional)
#' @param total_papers Total papers analyzed (optional)
update_audit_run <- function(
  con,
  run_id,
  status = NULL,
  backward_count = NULL,
  forward_count = NULL,
  missing_found = NULL,
  total_papers = NULL
) {
  updates <- c()
  params <- list()

  if (!is.null(status)) {
    updates <- c(updates, "status = ?")
    params <- c(params, list(status))
  }
  if (!is.null(backward_count)) {
    updates <- c(updates, "backward_count = ?")
    params <- c(params, list(as.integer(backward_count)))
  }
  if (!is.null(forward_count)) {
    updates <- c(updates, "forward_count = ?")
    params <- c(params, list(as.integer(forward_count)))
  }
  if (!is.null(missing_found)) {
    updates <- c(updates, "missing_found = ?")
    params <- c(params, list(as.integer(missing_found)))
  }
  if (!is.null(total_papers)) {
    updates <- c(updates, "total_papers = ?")
    params <- c(params, list(as.integer(total_papers)))
  }

  if (!is.null(status) && status %in% c("completed", "failed", "cancelled")) {
    updates <- c(updates, "completed_at = CURRENT_TIMESTAMP")
  }

  if (length(updates) == 0) {
    return(invisible(NULL))
  }

  sql <- paste0("UPDATE citation_audit_runs SET ", paste(updates, collapse = ", "), " WHERE id = ?")
  params <- c(params, list(run_id))
  dbExecute(con, sql, params)
  invisible(NULL)
}

#' Save citation audit results (bulk insert)
#' @param con DuckDB connection
#' @param run_id Audit run ID
#' @param notebook_id Notebook ID
#' @param results_df Data frame with columns: work_id, title, authors, year, doi,
#'   cited_by_count, backward_count, forward_count, collection_frequency
save_audit_results <- function(con, run_id, notebook_id, results_df) {
  if (is.null(results_df) || nrow(results_df) == 0) {
    return(invisible(0L))
  }

  # Generate UUIDs for each row
  ids <- vapply(seq_len(nrow(results_df)), function(i) uuid::UUIDgenerate(), character(1))

  insert_df <- data.frame(
    id = ids,
    run_id = run_id,
    notebook_id = notebook_id,
    work_id = as.character(results_df$work_id),
    title = as.character(results_df$title %||% NA_character_),
    authors = as.character(results_df$authors %||% NA_character_),
    year = as.integer(results_df$year %||% NA_integer_),
    doi = as.character(results_df$doi %||% NA_character_),
    cited_by_count = as.integer(results_df$cited_by_count %||% 0L),
    backward_count = as.integer(results_df$backward_count %||% 0L),
    forward_count = as.integer(results_df$forward_count %||% 0L),
    collection_frequency = as.integer(results_df$collection_frequency %||% 0L),
    imported = FALSE,
    stringsAsFactors = FALSE
  )

  dbWriteTable(con, "citation_audit_results", insert_df, append = TRUE)
  invisible(nrow(insert_df))
}

#' Get the latest audit run for a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Single-row data frame or NULL
get_latest_audit_run <- function(con, notebook_id) {
  result <- dbGetQuery(
    con,
    "
    SELECT * FROM citation_audit_runs
    WHERE notebook_id = ?
    ORDER BY created_at DESC
    LIMIT 1
  ",
    list(notebook_id)
  )
  if (nrow(result) == 0) {
    return(NULL)
  }
  result
}

#' Get audit results for a run
#' @param con DuckDB connection
#' @param run_id Audit run ID
#' @return Data frame of results ordered by collection_frequency DESC
get_audit_results <- function(con, run_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM citation_audit_results
    WHERE run_id = ?
    ORDER BY collection_frequency DESC
  ",
    list(run_id)
  )
}

#' Mark a single audit result as imported
#' @param con DuckDB connection
#' @param result_id Audit result ID
mark_audit_result_imported <- function(con, result_id) {
  dbExecute(
    con,
    "
    UPDATE citation_audit_results SET imported = TRUE WHERE id = ?
  ",
    list(result_id)
  )
  invisible(TRUE)
}

#' Delete an audit run and its results
#' @param con DuckDB connection
#' @param run_id Audit run ID
delete_audit_run <- function(con, run_id) {
  dbExecute(con, "DELETE FROM citation_audit_results WHERE run_id = ?", list(run_id))
  dbExecute(con, "DELETE FROM citation_audit_runs WHERE id = ?", list(run_id))
  invisible(TRUE)
}

#' Update imported flags for audit results matching papers in notebook
#' @param con DuckDB connection
#' @param run_id Audit run ID
#' @param notebook_id Notebook ID
check_audit_imports <- function(con, run_id, notebook_id) {
  dbExecute(
    con,
    "
    UPDATE citation_audit_results
    SET imported = TRUE
    WHERE run_id = ?
      AND work_id IN (SELECT paper_id FROM abstracts WHERE notebook_id = ?)
  ",
    list(run_id, notebook_id)
  )
  invisible(TRUE)
}

# ==============================================================================
# Document Figures — Stage 2: PDF Image Pipeline (Epic #44)
# ==============================================================================

#' Insert a single figure record
#' @param con DuckDB connection
#' @param figure_data Named list with figure metadata
#' @return Figure ID
db_insert_figure <- function(con, figure_data) {
  id <- if (!is.null(figure_data$id)) figure_data$id else uuid::UUIDgenerate()

  dbExecute(
    con,
    "
    INSERT INTO document_figures
      (id, document_id, notebook_id, page_number, file_path,
       extracted_caption, llm_description, figure_label,
       width, height, file_size, image_type, extraction_method,
       quality_score, is_excluded)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  ",
    list(
      id,
      figure_data$document_id,
      figure_data$notebook_id,
      as.integer(figure_data$page_number),
      figure_data$file_path,
      if (is.null(figure_data$extracted_caption)) NA_character_ else figure_data$extracted_caption,
      if (is.null(figure_data$llm_description)) NA_character_ else figure_data$llm_description,
      if (is.null(figure_data$figure_label)) NA_character_ else figure_data$figure_label,
      if (is.null(figure_data$width)) NA_integer_ else as.integer(figure_data$width),
      if (is.null(figure_data$height)) NA_integer_ else as.integer(figure_data$height),
      if (is.null(figure_data$file_size)) NA_integer_ else as.integer(figure_data$file_size),
      if (is.null(figure_data$image_type)) NA_character_ else figure_data$image_type,
      if (is.null(figure_data$extraction_method)) NA_character_ else figure_data$extraction_method,
      if (is.null(figure_data$quality_score)) NA_real_ else as.numeric(figure_data$quality_score),
      if (is.null(figure_data$is_excluded)) FALSE else as.logical(figure_data$is_excluded)
    )
  )

  id
}

#' Bulk insert figures from extraction pipeline
#' @param con DuckDB connection
#' @param figures_df Data frame with figure metadata (one row per figure)
#' @return Vector of inserted figure IDs
db_insert_figures_batch <- function(con, figures_df) {
  ids <- character(nrow(figures_df))

  for (i in seq_len(nrow(figures_df))) {
    row <- as.list(figures_df[i, ])
    ids[i] <- db_insert_figure(con, row)
  }

  ids
}

#' Get all figures for a document
#' @param con DuckDB connection
#' @param document_id Document ID
#' @return Data frame of figures
db_get_figures_for_document <- function(con, document_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM document_figures
    WHERE document_id = ?
    ORDER BY page_number, figure_label
  ",
    list(document_id)
  )
}

#' Get all figures for a notebook
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @return Data frame of figures
db_get_figures_for_notebook <- function(con, notebook_id) {
  dbGetQuery(
    con,
    "
    SELECT df.*, d.filename AS document_filename
    FROM document_figures df
    JOIN documents d ON df.document_id = d.id
    WHERE df.notebook_id = ?
    ORDER BY d.filename, df.page_number, df.figure_label
  ",
    list(notebook_id)
  )
}

#' Get non-excluded figures for slide generation
#' @param con DuckDB connection
#' @param notebook_id Notebook ID
#' @param document_ids Optional character vector to filter specific documents
#' @return Data frame of figures eligible for slides
db_get_slide_figures <- function(con, notebook_id, document_ids = NULL) {
  if (!is.null(document_ids) && length(document_ids) > 0) {
    placeholders <- paste(rep("?", length(document_ids)), collapse = ", ")
    sql <- sprintf(
      "
      SELECT * FROM document_figures
      WHERE notebook_id = ?
        AND document_id IN (%s)
        AND is_excluded = FALSE
      ORDER BY page_number, figure_label
    ",
      placeholders
    )
    dbGetQuery(con, sql, c(list(notebook_id), as.list(document_ids)))
  } else {
    dbGetQuery(
      con,
      "
      SELECT * FROM document_figures
      WHERE notebook_id = ?
        AND is_excluded = FALSE
      ORDER BY page_number, figure_label
    ",
      list(notebook_id)
    )
  }
}

#' Update a figure record
#' @param con DuckDB connection
#' @param figure_id Figure ID
#' @param ... Named fields to update (extracted_caption, llm_description,
#'   quality_score, is_excluded, etc.)
#' @return TRUE on success
db_update_figure <- function(con, figure_id, ...) {
  updates <- list(...)
  if (length(updates) == 0) {
    return(invisible(TRUE))
  }

  allowed_fields <- c(
    "extracted_caption",
    "llm_description",
    "figure_label",
    "quality_score",
    "is_excluded",
    "width",
    "height",
    "file_size",
    "image_type",
    "extraction_method",
    "presentation_hint"
  )
  fields <- intersect(names(updates), allowed_fields)
  if (length(fields) == 0) {
    return(invisible(TRUE))
  }

  set_clauses <- paste0(fields, " = ?", collapse = ", ")
  sql <- sprintf("UPDATE document_figures SET %s WHERE id = ?", set_clauses)

  params <- c(lapply(fields, function(f) updates[[f]]), list(figure_id))

  dbExecute(con, sql, params)
  invisible(TRUE)
}

#' Delete all figures for a document (DB rows + files)
#' @param con DuckDB connection
#' @param document_id Document ID
db_delete_figures_for_document <- function(con, document_id) {
  doc <- get_document(con, document_id)
  if (!is.null(doc)) {
    cleanup_figure_files(doc$notebook_id, document_id)
  }

  dbExecute(con, "DELETE FROM document_figures WHERE document_id = ?", list(document_id))
}

# ---- Research Refiner DB Helpers ----

#' Delete a refiner run and its results
#' @param con DuckDB connection
#' @param run_id Refiner run ID
delete_refiner_run <- function(con, run_id) {
  DBI::dbExecute(con, "DELETE FROM refiner_results WHERE run_id = ?", list(run_id))
  DBI::dbExecute(con, "DELETE FROM refiner_runs WHERE id = ?", list(run_id))
}

#' Create a new refiner run
#' @param con DuckDB connection
#' @param anchor_type Character: "seeds", "intent", or "both"
#' @param source_type Character: "notebook" or "fetch"
#' @param anchor_intent Optional natural language intent
#' @param anchor_seed_ids Optional JSON array of seed paper IDs
#' @param source_notebook_id Optional source notebook ID
#' @param mode Scoring mode: "discovery", "comprehensive", "emerging", "custom"
#' @param weights JSON string of weight configuration
#' @return Run ID
create_refiner_run <- function(
  con,
  anchor_type,
  source_type,
  anchor_intent = NULL,
  anchor_seed_ids = NULL,
  source_notebook_id = NULL,
  mode = "discovery",
  weights = NULL
) {
  id <- uuid::UUIDgenerate()
  dbExecute(
    con,
    "
    INSERT INTO refiner_runs (id, anchor_type, anchor_intent, anchor_seed_ids,
                               source_type, source_notebook_id, mode, weights)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
  ",
    list(
      id,
      anchor_type,
      anchor_intent %||% NA_character_,
      anchor_seed_ids %||% NA_character_,
      source_type,
      source_notebook_id %||% NA_character_,
      mode,
      weights %||% NA_character_
    )
  )
  id
}

#' Update a refiner run status
#' @param con DuckDB connection
#' @param run_id Run ID
#' @param status New status
#' @param total_candidates Total candidates (optional)
#' @param scored_count Scored count (optional)
update_refiner_run <- function(con, run_id, status = NULL, total_candidates = NULL, scored_count = NULL) {
  updates <- c()
  params <- list()

  if (!is.null(status)) {
    updates <- c(updates, "status = ?")
    params <- c(params, list(status))
  }
  if (!is.null(total_candidates)) {
    updates <- c(updates, "total_candidates = ?")
    params <- c(params, list(as.integer(total_candidates)))
  }
  if (!is.null(scored_count)) {
    updates <- c(updates, "scored_count = ?")
    params <- c(params, list(as.integer(scored_count)))
  }

  if (!is.null(status) && status %in% c("completed", "failed", "cancelled")) {
    updates <- c(updates, "completed_at = CURRENT_TIMESTAMP")
  }

  if (length(updates) == 0) {
    return(invisible(NULL))
  }

  sql <- paste0("UPDATE refiner_runs SET ", paste(updates, collapse = ", "), " WHERE id = ?")
  params <- c(params, list(run_id))
  dbExecute(con, sql, params)
  invisible(NULL)
}

#' Save refiner results (bulk insert)
#' @param con DuckDB connection
#' @param run_id Refiner run ID
#' @param results_df Data frame with scored candidates
#' @return Number of rows inserted
save_refiner_results <- function(con, run_id, results_df) {
  if (is.null(results_df) || nrow(results_df) == 0) {
    return(invisible(0L))
  }

  ids <- vapply(seq_len(nrow(results_df)), function(i) uuid::UUIDgenerate(), character(1))

  insert_df <- data.frame(
    id = ids,
    run_id = run_id,
    paper_id = as.character(results_df$paper_id),
    title = as.character(results_df$title %||% NA_character_),
    authors = as.character(results_df$authors %||% NA_character_),
    abstract = as.character(results_df$abstract %||% NA_character_),
    year = as.integer(results_df$year %||% NA_integer_),
    venue = as.character(results_df$venue %||% NA_character_),
    doi = as.character(results_df$doi %||% NA_character_),
    work_type = as.character(results_df$work_type %||% NA_character_),
    work_type_crossref = as.character(results_df$work_type_crossref %||% NA_character_),
    cited_by_count = as.integer(results_df$cited_by_count %||% 0L),
    fwci = as.numeric(results_df$fwci %||% NA_real_),
    seed_connectivity = as.numeric(results_df$seed_connectivity %||% 0),
    bridge_score = as.numeric(results_df$bridge_score %||% 0),
    citation_velocity = as.numeric(results_df$citation_velocity %||% 0),
    ubiquity_penalty = as.numeric(results_df$ubiquity_penalty %||% 0),
    utility_score = as.numeric(results_df$utility_score %||% 0),
    embedding_similarity = as.numeric(results_df$embedding_similarity %||% NA_real_),
    llm_utility_score = NA_real_,
    llm_rationale = NA_character_,
    user_action = "pending",
    stringsAsFactors = FALSE
  )

  dbWriteTable(con, "refiner_results", insert_df, append = TRUE)
  invisible(nrow(insert_df))
}

#' Get refiner results for a run
#' @param con DuckDB connection
#' @param run_id Refiner run ID
#' @return Data frame ordered by utility_score DESC
get_refiner_results <- function(con, run_id) {
  dbGetQuery(
    con,
    "
    SELECT * FROM refiner_results
    WHERE run_id = ?
    ORDER BY utility_score DESC
  ",
    list(run_id)
  )
}

#' Update user action on a refiner result
#' @param con DuckDB connection
#' @param result_id Result row ID
#' @param action "accepted", "rejected", or "pending"
update_refiner_result_action <- function(con, result_id, action) {
  dbExecute(
    con,
    "
    UPDATE refiner_results SET user_action = ? WHERE id = ?
  ",
    list(action, result_id)
  )
  invisible(TRUE)
}

#' Get the latest refiner run
#' @param con DuckDB connection
#' @return Single-row data frame or NULL
get_latest_refiner_run <- function(con) {
  result <- dbGetQuery(
    con,
    "
    SELECT * FROM refiner_runs
    ORDER BY created_at DESC
    LIMIT 1
  "
  )
  if (nrow(result) == 0) {
    return(NULL)
  }
  result
}
