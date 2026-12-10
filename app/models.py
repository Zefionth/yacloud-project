"""Схемы данных API «Кухня на неделю»."""

from datetime import datetime

from pydantic import BaseModel, Field


class Ingredient(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    qty: float | None = None
    unit: str | None = Field(default=None, max_length=20)


class RecipeIn(BaseModel):
    title: str = Field(min_length=1, max_length=120)
    description: str = Field(default="", max_length=2000)
    tags: list[str] = Field(default_factory=list)
    servings: int = Field(default=2, ge=1, le=50)
    time_min: int = Field(default=30, ge=1, le=1440)
    ingredients: list[Ingredient] = Field(default_factory=list)
    steps: list[str] = Field(default_factory=list)


class Recipe(RecipeIn):
    id: str
    created_at: datetime


class MenuDay(BaseModel):
    dishes: list[str] = Field(default_factory=list)
    recipe_ids: list[str] = Field(default_factory=list)


class MenuIn(BaseModel):
    days: dict[str, MenuDay] = Field(default_factory=dict)


class Menu(MenuIn):
    week: str
    updated_at: datetime


class PurchaseRequest(BaseModel):
    # week в теле — не обязателен: он уже есть в пути запроса.
    week: str | None = Field(default=None, pattern=r"^\d{4}-W\d{2}$")
